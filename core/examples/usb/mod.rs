//! Finds the iPhone for the tools that run on the computer.

use std::error::Error;

use idevice::usbmuxd::{Connection, UsbmuxdConnection, UsbmuxdDevice};

pub async fn iphone() -> Result<UsbmuxdDevice, Box<dyn Error>> {
    let devices = UsbmuxdConnection::default().await?.get_devices().await?;
    let iphone = devices
        .into_iter()
        .find(|device| device.connection_type == Connection::Usb);
    Ok(iphone.ok_or("No iPhone is connected with a cable.")?)
}
