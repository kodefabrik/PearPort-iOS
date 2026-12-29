//! Waits for an iPhone that is ready, and says what to do until then.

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
const UNLOCK: &str = "Unlock the iPhone.";
const TRUST: &str = "Unlock the iPhone and tap Trust. If it doesn't ask, unplug it and connect it again.";
const TURN_ON: &str = "
Developer Mode is off. On the iPhone:
  1. Open Settings > Privacy & Security and scroll to the bottom.
  2. Open Developer Mode, turn it on and tap Restart.
Leave the iPhone connected. This continues by itself.
";
const RESTARTING: &str = "The iPhone is restarting. Unlock it when it's back.";
const CONFIRM: &str = "Tap Turn On on the iPhone and enter the passcode.
If it doesn't ask, turn on Developer Mode in Settings again.";

/// What was found when looking for the iPhone.
#[derive(Clone, Copy, PartialEq)]
enum State {
    NoService,
    Disconnected,
    Locked,
    Untrusted,
    DeveloperModeOff,
    Ready,
}

/// Knows how far somebody is with Developer Mode, because the same state then needs other words.
#[derive(Default)]
struct Guide {
    was_off: bool,
    has_restarted: bool,
    shown: &'static str,
}

impl Guide {
    /// What to do now, unless it's what the window already says.
    fn next(&mut self, state: State) -> Option<&'static str> {
        self.was_off |= state == State::DeveloperModeOff;
        self.has_restarted |= self.was_off && matches!(state, State::NoService | State::Disconnected);
        let text = match state {
            State::NoService | State::Disconnected if self.was_off => RESTARTING,
            State::NoService => NO_SERVICE,
            State::Disconnected => CONNECT,
            State::Locked => UNLOCK,
            State::Untrusted => TRUST,
            State::DeveloperModeOff if self.has_restarted => CONFIRM,
            State::DeveloperModeOff => TURN_ON,
            State::Ready if self.was_off => "Developer Mode is on.",
            State::Ready => return None,
        };
        // Already asked to unlock it after the restart.
        let is_repeated = text == self.shown || (text == UNLOCK && self.shown == RESTARTING);
        if is_repeated {
            return None;
        }
        self.shown = text;
        Some(text)
    }
}

/// Tries again every second, so that nobody has to start the program twice.
pub async fn find() -> Outcome<UsbmuxdProvider> {
    let mut guide = Guide::default();
    let mut version = None;
    loop {
        let device = usb_device().await;
        let iphone = device.as_ref().ok().and_then(|device| {
            Some(device.as_ref()?.to_provider(UsbmuxdAddr::default(), "PearPort"))
        });
        let state = match &iphone {
            None if device.is_err() => State::NoService,
            None => State::Disconnected,
            Some(iphone) => {
                if version.is_none() {
                    version = ios_version(iphone).await;
                    if let Some(version) = &version {
                        println!("Found an iPhone with iOS {version}.");
                        if is_too_old(version) {
                            return Err(format!("PearPort needs iOS {OLDEST_IOS}.0 or newer.").into());
                        }
                    }
                }
                // A locked iPhone sometimes doesn't answer at all.
                timeout(Duration::from_secs(10), check(iphone)).await.unwrap_or(State::Locked)
            }
        };
        if let Some(text) = guide.next(state) {
            println!("{text}");
        }
        if let (State::Ready, Some(iphone)) = (state, iphone) {
            return Ok(iphone);
        }
        sleep(Duration::from_secs(1)).await;
    }
}

async fn usb_device() -> Result<Option<UsbmuxdDevice>, IdeviceError> {
    let devices = UsbmuxdConnection::default().await?.get_devices().await?;
    Ok(devices.into_iter().find(|device| device.connection_type == Connection::Usb))
}

/// iOS says it to every computer, also while the iPhone is locked.
async fn ios_version(iphone: &UsbmuxdProvider) -> Option<String> {
    let version = async {
        let mut lockdown = LockdownClient::connect(iphone).await?;
        lockdown.get_value(Some("ProductVersion"), None).await
    };
    timeout(Duration::from_secs(5), version).await.ok()?.ok()?.into_string()
}

/// A version that can't be read is left for iOS to decide.
fn is_too_old(version: &str) -> bool {
    let major = version.split('.').next().and_then(|major| major.parse::<u32>().ok());
    major.is_some_and(|major| major < OLDEST_IOS)
}

async fn check(iphone: &UsbmuxdProvider) -> State {
    let Ok(record) = iphone.get_pairing_file().await else { return State::Untrusted };
    let Ok(mut lockdown) = LockdownClient::connect(iphone).await else { return State::Locked };
    match lockdown.start_session(&record).await {
        Ok(_) => {}
        Err(IdeviceError::InvalidHostID) => return State::Untrusted,
        Err(_) => return State::Locked,
    }
    let mode = lockdown
        .get_value(Some("DeveloperModeStatus"), Some("com.apple.security.mac.amfi"))
        .await;
    match mode.map(|mode| mode.as_boolean()) {
        Ok(Some(true)) => State::Ready,
        Ok(Some(false)) => {
            // iOS hides the setting at first. Turning it on from here only works without a
            // passcode, so that is left to the user.
            match reveal_developer_mode(iphone).await {
                Ok(()) => State::DeveloperModeOff,
                Err(_) => State::Locked,
            }
        }
        _ => State::Locked,
    }
}

async fn reveal_developer_mode(iphone: &UsbmuxdProvider) -> Result<(), IdeviceError> {
    AmfiClient::connect(iphone).await?.reveal_developer_mode_option_in_ui().await
}

#[cfg(test)]
mod tests {
    use super::*;

    fn texts(states: &[State]) -> Vec<&'static str> {
        let mut guide = Guide::default();
        states.iter().filter_map(|state| guide.next(*state)).collect()
    }

    #[test]
    fn needs_ios_27() {
        assert!(is_too_old("26.6.1"));
        assert!(!is_too_old("27.0"));
        assert!(!is_too_old("28"));
        assert!(!is_too_old(""));
    }

    #[test]
    fn says_nothing_when_everything_is_ready() {
        assert!(texts(&[State::Ready]).is_empty());
    }

    #[test]
    fn guides_through_developer_mode_and_its_restart() {
        use State::*;
        let steps = [
            Disconnected, Disconnected, Untrusted, DeveloperModeOff, DeveloperModeOff, Disconnected,
            Disconnected, Locked, DeveloperModeOff, DeveloperModeOff, Ready,
        ];
        let expected = [CONNECT, TRUST, TURN_ON, RESTARTING, CONFIRM, "Developer Mode is on."];
        assert_eq!(texts(&steps), expected);
    }

    #[test]
    fn a_missing_service_during_the_restart_is_not_a_missing_itunes() {
        // On Linux, the service only runs while an iPhone is connected.
        assert_eq!(texts(&[State::DeveloperModeOff, State::NoService]), [TURN_ON, RESTARTING]);
        assert_eq!(texts(&[State::DeveloperModeOff, State::NoService, State::DeveloperModeOff]), [TURN_ON, RESTARTING, CONFIRM]);
    }
}
