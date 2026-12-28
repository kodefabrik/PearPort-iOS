//! Gives PearPort on a connected iPhone its own pairing record.
//!
//! Runs on the computer, through "./build.sh pair". The app can't make the record
//! itself: iOS only accepts new pairings over the cable.

use std::error::Error;

use idevice::{
    IdeviceService,
    afc::opcode::AfcFopenMode,
    house_arrest::HouseArrestClient,
    installation_proxy::InstallationProxyClient,
    lockdown::LockdownClient,
    usbmuxd::{Connection, UsbmuxdAddr, UsbmuxdConnection},
};
use uuid::Uuid;

/// The installed app has a prefix in front of this, which depends on the account.
const BUNDLE_ID: &str = "io.github.kodefabrik.pearport";
const RECORD_PATH: &str = "/Documents/PairingRecord.plist";

fn new_id() -> String {
    Uuid::new_v4().to_string().to_uppercase()
}

#[tokio::main(flavor = "current_thread")]
async fn main() -> Result<(), Box<dyn Error>> {
    let device = UsbmuxdConnection::default()
        .await?
        .get_devices()
        .await?
        .into_iter()
        .find(|device| device.connection_type == Connection::Usb)
        .ok_or("No iPhone is connected with a cable.")?;
    let provider = device.to_provider(UsbmuxdAddr::default(), "PearPort");

    // Look for the app first, so that a missing one doesn't leave a useless pairing.
    let apps = InstallationProxyClient::connect(&provider)
        .await?
        .get_apps(Some("User"), None)
        .await?;
    let app = apps
        .into_keys()
        .find(|id| id.ends_with(BUNDLE_ID))
        .ok_or("PearPort is not installed on this iPhone. Run ./build.sh first.")?;

    println!("Unlock the iPhone, tap Trust and enter its passcode.");
    let mut lockdown = LockdownClient::connect(&provider).await?;
    // New IDs, so that this is a pairing of its own next to the one of this computer.
    let mut record = lockdown.pair(new_id(), new_id(), Some("PearPort")).await?;
    lockdown.start_session(&record).await?;
    println!("Paired.");
    for key in ["EnableWifiConnections", "EnableWifiDebugging"] {
        let value = lockdown
            .get_value(Some(key), Some("com.apple.mobile.wireless_lockdown"))
            .await;
        let state = value.ok().and_then(|value| value.as_boolean());
        println!("{key}: {}", state.map_or("not set".into(), |on| on.to_string()));
    }

    record.udid = Some(device.udid.clone());
    let record = record.serialize()?;
    let mut files = HouseArrestClient::connect(&provider)
        .await?
        .vend_container(app)
        .await?;
    let mut file = files.open(RECORD_PATH, AfcFopenMode::WrOnly).await?;
    file.write_entire(&record).await?;
    file.close().await?;
    // The file is only complete after closing, so check what arrived.
    let mut file = files.open(RECORD_PATH, AfcFopenMode::RdOnly).await?;
    let arrived = file.read_entire().await?;
    file.close().await?;
    if arrived != record {
        return Err("The pairing record did not arrive in full. Try again.".into());
    }
    println!("PearPort has its pairing record.");
    Ok(())
}
