//! Installs Apple's developer image on a connected iPhone.
//!
//! Runs on the computer, through "./build.sh image".

mod usb;

use std::{error::Error, path::Path};

use idevice::{IdeviceService, core_device_proxy::CoreDeviceProxy, usbmuxd::UsbmuxdAddr};
use pearport_core::image;

#[tokio::main(flavor = "current_thread")]
async fn main() -> Result<(), Box<dyn Error>> {
    let folder = std::env::args().nth(1).ok_or("Usage: image <folder>")?;
    let provider = usb::iphone().await?.to_provider(UsbmuxdAddr::default(), "PearPort");
    let proxy = CoreDeviceProxy::connect(&provider).await?;
    println!("Checking and installing the developer image...");
    if image::install(proxy, Path::new(&folder)).await? {
        println!("The developer image is installed.");
    } else {
        println!("The developer image is already installed.");
    }
    Ok(())
}
