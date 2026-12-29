//! Waits for an iPhone that is ready, and says what is missing.

use std::time::Duration;

use idevice::{
    IdeviceError, IdeviceService,
    amfi::AmfiClient,
    lockdown::LockdownClient,
    provider::{IdeviceProvider, UsbmuxdProvider},
    usbmuxd::{Connection, UsbmuxdAddr, UsbmuxdConnection, UsbmuxdDevice},
};
use tokio::time::{sleep, timeout};

use crate::Outcome;

const OLDEST_IOS: u32 = 27;

#[cfg(windows)]
const NO_SERVICE: &str = "Install iTunes from https://apple.co/ms and open it once. Windows needs it to find the iPhone.";
#[cfg(not(windows))]
const NO_SERVICE: &str = CONNECT;
const CONNECT: &str = "Connect the iPhone with a cable and unlock it.";
const TRUST: &str = "Unlock the iPhone and tap Trust. If it doesn't ask, unplug it and connect it again.";
const DEVELOPER_MODE: &str = "On the iPhone, turn on Settings > Privacy & Security > Developer Mode. It restarts and asks once more, and this continues by itself.";

/// Tries again every second, so that nobody has to start the program twice.
pub async fn find() -> Outcome<UsbmuxdProvider> {
    let mut shown = "";
    loop {
        let missing = match usb_device().await {
            Err(_) => NO_SERVICE,
            Ok(None) => CONNECT,
            Ok(Some(device)) => {
                let iphone = device.to_provider(UsbmuxdAddr::default(), "PearPort");
                match timeout(Duration::from_secs(10), check(&iphone)).await {
                    Ok(Ok(State::Ready(version))) => {
                        println!("Found an iPhone with iOS {version}.");
                        return Ok(iphone);
                    }
                    Ok(Ok(State::TooOld(version))) => {
                        return Err(format!(
                            "PearPort needs iOS {OLDEST_IOS}.0 or newer, and this iPhone has iOS {version}."
                        )
                        .into());
                    }
                    Ok(Ok(State::NoDeveloperMode)) => DEVELOPER_MODE,
                    Ok(Err(_)) | Err(_) => TRUST,
                }
            }
        };
        if missing != shown {
            println!("{missing}");
            shown = missing;
        }
        sleep(Duration::from_secs(1)).await;
    }
}

async fn usb_device() -> Result<Option<UsbmuxdDevice>, IdeviceError> {
    let devices = UsbmuxdConnection::default().await?.get_devices().await?;
    Ok(devices.into_iter().find(|device| device.connection_type == Connection::Usb))
}

enum State {
    Ready(String),
    TooOld(String),
    NoDeveloperMode,
}

/// Fails as long as the iPhone is locked or doesn't trust this computer.
async fn check(iphone: &UsbmuxdProvider) -> Result<State, IdeviceError> {
    let mut lockdown = LockdownClient::connect(iphone).await?;
    let version = lockdown.get_value(Some("ProductVersion"), None).await?;
    let version = version.as_string().unwrap_or_default().to_owned();
    if is_too_old(&version) {
        return Ok(State::TooOld(version));
    }
    lockdown.start_session(&iphone.get_pairing_file().await?).await?;
    let mode = lockdown
        .get_value(Some("DeveloperModeStatus"), Some("com.apple.security.mac.amfi"))
        .await?;
    if mode.as_boolean() != Some(false) {
        return Ok(State::Ready(version));
    }
    // iOS hides the setting at first. Turning it on from here only works without a passcode.
    AmfiClient::connect(iphone).await?.reveal_developer_mode_option_in_ui().await?;
    Ok(State::NoDeveloperMode)
}

/// A version that can't be read is left for iOS to decide.
fn is_too_old(version: &str) -> bool {
    version.split('.').next().and_then(|major| major.parse().ok()).is_some_and(|major: u32| major < OLDEST_IOS)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn needs_ios_27() {
        assert!(is_too_old("26.6.1"));
        assert!(!is_too_old("27.0"));
        assert!(!is_too_old("28"));
        assert!(!is_too_old(""));
    }
}
