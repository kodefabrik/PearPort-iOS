//! PearPort Helper: installs Apple's developer image on the connected iPhone. PearPort needs it
//! to set the location. For everybody who uses the ready-made app, on Windows and macOS.

mod download;
mod iphone;

use std::{
    error::Error,
    io::{self, IsTerminal},
    time::Duration,
};

use idevice::{IdeviceService, core_device_proxy::CoreDeviceProxy, provider::IdeviceProvider};
use pearport_core::image::{Installer, assets};
use tokio::time::timeout;

/// The handshakes wait forever by themselves if the iPhone stays silent.
const CONNECT_LIMIT: Duration = Duration::from_secs(30);
/// Includes a request to Apple and copying 20 MB.
const INSTALL_LIMIT: Duration = Duration::from_secs(180);

const SILENT: &str = "The iPhone doesn't answer. Unlock it and start PearPort Helper again.";

type Outcome<T> = Result<T, Box<dyn Error>>;

#[tokio::main(flavor = "current_thread")]
async fn main() {
    if std::env::args().any(|argument| argument == "--licenses") {
        print!("{}", include_str!("../Licenses.txt"));
        return;
    }
    println!("PearPort Helper {}", env!("CARGO_PKG_VERSION"));
    println!("Installs Apple's developer image, which PearPort needs to set the location.\n");

    match run().await {
        Ok(()) => println!("\nOpen PearPort on the iPhone, then touch and hold the map."),
        Err(problem) => println!("\nThat didn't work: {}", describe(&*problem)),
    }
    // The window would close at once after a double-click.
    if io::stdin().is_terminal() {
        println!("\nPress Enter to finish.");
        let _ = io::stdin().read_line(&mut String::new());
    }
}

async fn run() -> Outcome<()> {
    let iphone = iphone::find().await?;
    if connect(&iphone).await?.is_done().await? {
        println!("The developer image is already installed.");
        return Ok(());
    }
    println!("Downloading the developer image, about 20 MB...");
    let assets = assets(download::files().await?)?;

    println!("Installing it. Leave the iPhone connected...");
    // A new connection, because the download can take long.
    let mut installer = connect(&iphone).await?;
    timeout(INSTALL_LIMIT, installer.install(&assets)).await.map_err(|_| SILENT)??;
    println!("The developer image is installed.");
    Ok(())
}

async fn connect(iphone: &dyn IdeviceProvider) -> Outcome<Installer> {
    let work = async { Installer::connect(CoreDeviceProxy::connect(iphone).await?).await };
    Ok(timeout(CONNECT_LIMIT, work).await.map_err(|_| SILENT)??)
}

/// An error with its causes. The libraries leave those out of their own texts.
fn describe(error: &dyn Error) -> String {
    let mut text = error.to_string();
    let mut cause = error.source();
    while let Some(error) = cause {
        text = format!("{text}: {error}");
        cause = error.source();
    }
    text
}
