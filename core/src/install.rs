//! Installs the developer image from the iPhone PearPort runs on, over its own Wi-Fi.

use std::{cell::Cell, error::Error, path::Path, time::Duration};

use idevice::{
    IdeviceError, IdeviceService, core_device_proxy::CoreDeviceProxy, heartbeat::HeartbeatClient,
    lockdown::LockdownClient, pairing_file::PairingFile,
};
use tokio::{runtime::Builder, select, time::timeout};

use crate::{
    direct::{ThisDevice, own_address},
    image,
};

/// The handshakes wait forever by themselves if the other side stays silent.
const CONNECT_LIMIT: Duration = Duration::from_secs(10);
/// Includes a request to Apple and copying 20 MB.
const INSTALL_LIMIT: Duration = Duration::from_secs(90);

/// What happened, or what went wrong, as text for the user.
pub type Outcome = Result<String, String>;

/// Blocks until the image is installed or something failed.
pub fn install(record: &[u8], folder: &Path) -> Outcome {
    let record = PairingFile::from_bytes(record)
        .map_err(|_| "The pairing record is damaged or not a lockdown record.")?;
    let (_, address) = own_address().ok_or("This iPhone isn't connected to Wi-Fi.")?;
    let runtime = Builder::new_current_thread()
        .enable_all()
        .build()
        .map_err(|error| describe(&error))?;
    runtime.block_on(run(ThisDevice { address, record }, folder))
}

async fn run(device: ThisDevice, folder: &Path) -> Outcome {
    let step = Step::default();
    let (heartbeat, proxy) = step.limit(CONNECT_LIMIT, connect(&device, &step)).await?;

    step.0.set("Developer image");
    let new = select! {
        new = step.limit(INSTALL_LIMIT, image::install(proxy, folder)) => new?,
        end = answer(heartbeat) => return Err(format!("Heartbeat: {}", describe(&end))),
    };
    let outcome = if new { "Developer image installed" } else { "Developer image already installed" };
    Ok(outcome.into())
}

async fn connect(
    device: &ThisDevice,
    step: &Step,
) -> Result<(HeartbeatClient, CoreDeviceProxy), IdeviceError> {
    // The other steps do these two again by themselves. Doing them separately first
    // shows whether iOS closed the route or refused the pairing record.
    step.0.set("Direct route");
    let mut lockdown = LockdownClient::connect(device).await?;
    lockdown.idevice.get_type().await?;
    step.0.set("Pairing record");
    lockdown.start_session(&device.record).await?;

    step.0.set("Heartbeat");
    let heartbeat = HeartbeatClient::connect(device).await?;
    step.0.set("Tunnel");
    let proxy = CoreDeviceProxy::connect(device).await?;
    Ok((heartbeat, proxy))
}

/// Answers the heartbeat until it fails. iOS closes the other services without it.
async fn answer(mut heartbeat: HeartbeatClient) -> IdeviceError {
    let mut interval = 15;
    loop {
        // Some slack, because the phone doesn't send at the exact second.
        match heartbeat.get_marco(interval + 10).await {
            Ok(next) => interval = next,
            Err(error) => return error,
        }
        if let Err(error) = heartbeat.send_polo().await {
            return error;
        }
    }
}

/// The step that runs now, to explain a failure.
#[derive(Default)]
struct Step(Cell<&'static str>);

impl Step {
    async fn limit<T>(
        &self,
        limit: Duration,
        work: impl Future<Output = Result<T, IdeviceError>>,
    ) -> Result<T, String> {
        let problem = match timeout(limit, work).await {
            Ok(Ok(value)) => return Ok(value),
            Ok(Err(error)) => describe(&error),
            Err(_) => format!("no answer within {} s", limit.as_secs()),
        };
        Err(format!("{}: {problem}", self.0.get()))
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn refuses_a_damaged_record() {
        let problem = install(b"not a pairing record", Path::new("")).unwrap_err();
        assert!(problem.contains("pairing record"), "{problem}");
    }

    #[tokio::test]
    async fn names_the_step_that_got_no_answer() {
        let step = Step::default();
        step.0.set("Tunnel");
        let silence = std::future::pending::<Result<(), IdeviceError>>();
        let problem = step.limit(Duration::from_millis(1), silence).await.unwrap_err();
        assert!(problem.starts_with("Tunnel: no answer"), "{problem}");
    }

    #[test]
    fn describes_the_cause_of_an_error() {
        let refused = std::io::Error::from(std::io::ErrorKind::ConnectionRefused);
        let text = describe(&IdeviceError::from(refused));
        assert_eq!(text, "device socket io failed: connection refused");
    }
}
