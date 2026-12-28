//! Installs Apple's developer image on a connected iPhone.
//!
//! Runs on the computer, through "./build.sh image". The image stays until the iPhone
//! restarts, and Apple signs it for this one iPhone, which needs an internet connection.

mod usb;

use std::{error::Error, path::Path};

use idevice::{
    IdeviceService,
    core_device_proxy::CoreDeviceProxy,
    cryptexd::{install_ddi, installed_ddi},
    rsd::RsdHandshake,
    usbmuxd::UsbmuxdAddr,
};
use pearport_core::image::read_image;

#[tokio::main(flavor = "current_thread")]
async fn main() -> Result<(), Box<dyn Error>> {
    let folder = std::env::args().nth(1).ok_or("Usage: image <folder>")?;
    let provider = usb::iphone().await?.to_provider(UsbmuxdAddr::default(), "PearPort");

    let proxy = CoreDeviceProxy::connect(&provider).await?;
    let port = proxy.tunnel_info().server_rsd_port;
    let mut tunnel = proxy.create_software_tunnel()?.to_async_handle();
    let mut services = RsdHandshake::new(tunnel.connect(port).await?).await?;

    if installed_ddi(&mut tunnel, &mut services).await?.is_some() {
        println!("The developer image is already installed.");
        return Ok(());
    }
    println!("Installing the developer image...");
    let assets = read_image(Path::new(&folder)).await?;
    install_ddi(&mut tunnel, &mut services, &assets).await?;
    println!("The developer image is installed. It stays until the iPhone restarts.");
    Ok(())
}
