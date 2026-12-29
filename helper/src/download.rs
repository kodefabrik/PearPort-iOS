//! Gets the image. The iPhone only accepts it with a signature from Apple, so a changed file
//! can't be installed.

use std::time::Duration;

use pearport_core::image::FILES;
use reqwest::Client;

use crate::Outcome;

const SOURCE: &str = "https://raw.githubusercontent.com/doronz88/DeveloperDiskImage/main/PersonalizedImages/Xcode_iOS_DDI_Cryptex";

/// Returns the contents in the order of `FILES`. Nothing is saved on the computer.
pub async fn files() -> Outcome<[Vec<u8>; 5]> {
    // Fails only if there already is one.
    let _ = rustls_rustcrypto::provider().install_default();
    let client = Client::builder()
        .connect_timeout(Duration::from_secs(20))
        .read_timeout(Duration::from_secs(30))
        .build()?;
    let mut contents = Vec::new();
    for name in FILES {
        let answer = client.get(format!("{SOURCE}/{name}")).send().await?.error_for_status()?;
        contents.push(answer.bytes().await?.into());
    }
    Ok(contents.try_into().expect("one for each file"))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    #[ignore = "downloads 20 MB"]
    async fn downloads_a_complete_image() {
        assert!(pearport_core::image::assets(files().await.unwrap()).is_ok());
    }
}
