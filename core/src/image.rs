//! Apple's developer image, which contains the services that simulate a location.

use std::path::Path;

use idevice::{IdeviceError, cryptexd::Cryptex1Assets, tss::select_cryptex_build_identity};

/// Reads the files as they are named in the DeveloperDiskImage repository.
pub async fn read_image(folder: &Path) -> Result<Cryptex1Assets, IdeviceError> {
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

    #[tokio::test]
    async fn refuses_an_incomplete_folder() {
        let folder = std::env::temp_dir().join("pearport-no-image-here");
        assert!(read_image(&folder).await.is_err());
    }
}
