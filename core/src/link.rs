//! A connection to this iPhone's location simulation.
//!
//! Everything runs on one thread that owns the connection and handles one command at a
//! time. The simulated location is expected to end when that thread does.

use std::{
    error::Error,
    path::{Path, PathBuf},
    sync::{Arc, Mutex},
    thread::{self, JoinHandle},
    time::Duration,
};

use idevice::{
    IdeviceError, IdeviceService, ReadWrite, RsdService,
    core_device_proxy::CoreDeviceProxy,
    cryptexd::{Cryptex1Assets, install_ddi},
    dvt::{location_simulation::LocationSimulationClient, remote_server::RemoteServerClient},
    heartbeat::HeartbeatClient,
    lockdown::LockdownClient,
    pairing_file::PairingFile,
    rsd::RsdHandshake,
    tcp::handle::AdapterHandle,
    tss::select_cryptex_build_identity,
};
use tokio::{
    runtime::Builder,
    sync::{mpsc, oneshot},
    time::{Instant, sleep, timeout},
};

use crate::direct::{ThisDevice, own_address};

/// The handshakes wait forever by themselves if the other side stays silent.
const SETUP_LIMIT: Duration = Duration::from_secs(10);
const COMMAND_LIMIT: Duration = Duration::from_secs(5);
/// Includes a request to Apple and copying 20 MB.
const IMAGE_LIMIT: Duration = Duration::from_secs(90);

type RemoteServer = RemoteServerClient<Box<dyn ReadWrite>>;
/// What happened, or what went wrong, as text for the user.
pub type Outcome = Result<String, String>;

pub enum Action {
    PrepareImage(PathBuf),
    Set { latitude: f64, longitude: f64 },
    Clear,
}

struct Command {
    action: Action,
    reply: oneshot::Sender<Outcome>,
}

pub struct Link {
    commands: mpsc::Sender<Command>,
    status: Arc<Status>,
    thread: JoinHandle<()>,
}

impl Link {
    /// Blocks until the connection is ready or failed.
    pub fn connect(record: &[u8]) -> Result<(Self, String), String> {
        let record = PairingFile::from_bytes(record)
            .map_err(|_| "The pairing record is damaged or not a lockdown record.")?;
        let (interface, address) =
            own_address().ok_or("No Wi-Fi address. Connect the iPhone to Wi-Fi.")?;
        let runtime = Builder::new_current_thread()
            .enable_all()
            .build()
            .map_err(|error| describe(&error))?;

        let status = Arc::new(Status::default());
        let (ready, is_ready) = oneshot::channel();
        let (commands, inbox) = mpsc::channel(1);
        let device = ThisDevice { address, record };
        let session_status = status.clone();
        let thread = thread::spawn(move || {
            runtime.block_on(run(device, session_status, ready, inbox));
        });

        let details = is_ready
            .blocking_recv()
            .unwrap_or_else(|_| Err(status.explain("The connection code crashed.")))?;
        let link = Self { commands, status, thread };
        Ok((link, format!("{details}, over {interface}")))
    }

    /// Blocks until the action is done or failed.
    pub fn perform(&self, action: Action) -> Outcome {
        let ended = || Err(self.status.explain("The connection has ended."));
        let (reply, outcome) = oneshot::channel();
        if self.commands.blocking_send(Command { action, reply }).is_err() {
            return ended();
        }
        outcome.blocking_recv().unwrap_or_else(|_| ended())
    }

    /// Blocks until everything has ended, because iOS allows one heartbeat for each
    /// pairing and the next connection needs it.
    pub fn disconnect(self) {
        drop(self.commands);
        let _ = self.thread.join();
    }
}

/// Where the connection is, to explain a failure.
#[derive(Default)]
struct Status {
    step: Mutex<&'static str>,
    heartbeat_end: Mutex<Option<String>>,
}

impl Status {
    fn step(&self, step: &'static str) {
        *self.step.lock().unwrap() = step;
    }

    fn explain(&self, problem: &str) -> String {
        let step = *self.step.lock().unwrap();
        match &*self.heartbeat_end.lock().unwrap() {
            Some(end) => format!("{step}: {problem} (heartbeat {end})"),
            None => format!("{step}: {problem}"),
        }
    }

    /// Runs one part of the connection with a time limit.
    async fn limit<T>(
        &self,
        limit: Duration,
        work: impl Future<Output = Result<T, IdeviceError>>,
    ) -> Result<T, String> {
        match timeout(limit, work).await {
            Ok(result) => result.map_err(|error| self.explain(&describe(&error))),
            Err(_) => Err(self.explain(&format!("no answer within {} s", limit.as_secs()))),
        }
    }
}

/// An error with its causes. The library's own texts leave those out.
fn describe(error: &dyn Error) -> String {
    let mut text = error.to_string();
    let mut cause = error.source();
    while let Some(error) = cause {
        text = format!("{text}: {error}");
        cause = error.source();
    }
    text
}

struct Tunnel {
    adapter: AdapterHandle,
    port: u16,
}

async fn run(
    device: ThisDevice,
    status: Arc<Status>,
    ready: oneshot::Sender<Outcome>,
    mut inbox: mpsc::Receiver<Command>,
) {
    let started = Instant::now();
    let setup = status.limit(SETUP_LIMIT, async {
        let (mut tunnel, version) = open_tunnel(&device, &status).await?;
        let server = open_server(&mut tunnel, &status).await?;
        Ok((tunnel, version, server))
    });
    let (mut tunnel, version, mut server) = match setup.await {
        Ok(parts) => parts,
        Err(problem) => return drop(ready.send(Err(problem))),
    };
    let image = if server.is_some() { "ready" } else { "developer image missing" };
    let time = started.elapsed().as_secs_f64();
    let _ = ready.send(Ok(format!("iOS {version}, {image}, in {time:.2} s")));

    // Without the developer image there is no location service to talk to yet.
    let mut server = loop {
        if let Some(server) = server.take() {
            break server;
        }
        let Some(Command { action, reply }) = inbox.recv().await else { return };
        let outcome = if let Action::PrepareImage(folder) = action {
            let install = install_image(&mut tunnel, &folder, &status);
            status.limit(IMAGE_LIMIT, install).await.map(|new| {
                server = Some(new);
                "Developer image installed".into()
            })
        } else {
            Err("The developer image is missing.".into())
        };
        let _ = reply.send(outcome);
    };

    status.step("Location service");
    let mut location = match LocationSimulationClient::new(&mut server).await {
        Ok(location) => location,
        // Dropping the inbox tells the next command.
        Err(error) => {
            *status.heartbeat_end.lock().unwrap() = Some(describe(&error));
            return;
        }
    };
    while let Some(Command { action, reply }) = inbox.recv().await {
        let outcome = match action {
            Action::Set { latitude, longitude } => status
                .limit(COMMAND_LIMIT, location.set(latitude, longitude))
                .await
                .map(|()| "Location set".into()),
            Action::Clear => status
                .limit(COMMAND_LIMIT, location.clear())
                .await
                .map(|()| "Location cleared".into()),
            Action::PrepareImage(_) => Ok("The developer image is already installed".into()),
        };
        let failed = outcome.is_err();
        let _ = reply.send(outcome);
        if failed {
            // A late answer would be taken for the answer to the next command.
            return;
        }
    }
}

/// Goes from lockdownd to a tunnel with the iPhone's developer services.
async fn open_tunnel(
    device: &ThisDevice,
    status: &Arc<Status>,
) -> Result<(Tunnel, String), IdeviceError> {
    // The other steps do these two again by themselves. Doing them separately first
    // shows whether iOS closed the route or refused the pairing record.
    status.step("Direct route");
    let mut lockdown = LockdownClient::connect(device).await?;
    lockdown.idevice.get_type().await?;
    status.step("Pairing record");
    lockdown.start_session(&device.record).await?;
    let version = lockdown.get_value(Some("ProductVersion"), None).await?;
    let version = version.as_string().unwrap_or("unknown").to_owned();

    // iOS closes the other services when nobody answers its heartbeat.
    status.step("Heartbeat");
    let heartbeat = HeartbeatClient::connect(device).await?;
    tokio::spawn(answer_heartbeat(heartbeat, status.clone()));

    status.step("Tunnel");
    let proxy = CoreDeviceProxy::connect(device).await?;
    let port = proxy.tunnel_info().server_rsd_port;
    let adapter = proxy.create_software_tunnel()?.to_async_handle();
    Ok((Tunnel { adapter, port }, version))
}

async fn answer_heartbeat(mut heartbeat: HeartbeatClient, status: Arc<Status>) {
    let started = Instant::now();
    let mut interval = 15;
    let error = loop {
        // Some slack, because the phone doesn't send at the exact second.
        match heartbeat.get_marco(interval + 10).await {
            Ok(next) => interval = next,
            Err(error) => break error,
        }
        if let Err(error) = heartbeat.send_polo().await {
            break error;
        }
    };
    let end = format!("ended after {} s: {}", started.elapsed().as_secs(), describe(&error));
    *status.heartbeat_end.lock().unwrap() = Some(end);
}

/// Opens the developer server, or returns nothing if the developer image is missing.
async fn open_server(
    tunnel: &mut Tunnel,
    status: &Status,
) -> Result<Option<RemoteServer>, IdeviceError> {
    status.step("Service list");
    let mut services = list_services(tunnel).await?;
    if !services.services.contains_key(&*RemoteServer::rsd_service_name()) {
        return Ok(None);
    }
    status.step("Developer server");
    let mut server = RemoteServer::connect_rsd(&mut tunnel.adapter, &mut services).await?;
    // It introduces itself first.
    server.read_message(0).await?;
    Ok(Some(server))
}

async fn list_services(tunnel: &mut Tunnel) -> Result<RsdHandshake, IdeviceError> {
    let stream = tunnel.adapter.connect(tunnel.port).await?;
    RsdHandshake::new(stream).await
}

async fn install_image(
    tunnel: &mut Tunnel,
    folder: &Path,
    status: &Status,
) -> Result<RemoteServer, IdeviceError> {
    status.step("Developer image");
    let assets = read_image(folder).await?;
    let mut services = list_services(tunnel).await?;
    install_ddi(&mut tunnel.adapter, &mut services, &assets).await?;
    // The services inside the image take a moment to start.
    loop {
        if let Some(server) = open_server(tunnel, status).await? {
            return Ok(server);
        }
        sleep(Duration::from_millis(500)).await;
    }
}

/// Reads the files as they are named in the DeveloperDiskImage repository.
async fn read_image(folder: &Path) -> Result<Cryptex1Assets, IdeviceError> {
    let read = |name: &str| tokio::fs::read(folder.join(name));
    let manifest: plist::Dictionary = plist::from_bytes(&read("BuildManifest.plist").await?)?;
    Ok(Cryptex1Assets::from_parts(
        read("Image.dmg").await?,
        read("Image.dmg.trustcache").await?,
        read("Image.dmg.cryptex_info").await?,
        read("Image.dmg.root_hash").await?,
        select_cryptex_build_identity(&manifest)?.clone(),
    ))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn refuses_a_damaged_record() {
        let problem = Link::connect(b"not a pairing record").err().unwrap();
        assert!(problem.contains("pairing record"), "{problem}");
    }

    #[tokio::test]
    async fn names_the_step_that_got_no_answer() {
        let status = Status::default();
        status.step("Tunnel");
        let silence = std::future::pending::<Result<(), IdeviceError>>();
        let problem = status.limit(Duration::from_millis(1), silence).await.unwrap_err();
        assert!(problem.starts_with("Tunnel: no answer"), "{problem}");
    }

    #[test]
    fn describes_the_cause_of_an_error() {
        let refused = std::io::Error::from(std::io::ErrorKind::ConnectionRefused);
        let text = describe(&IdeviceError::from(refused));
        assert_eq!(text, "device socket io failed: connection refused");
    }
}
