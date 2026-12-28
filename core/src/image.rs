//! Apple's developer image, which contains the service that sets the location.

use std::path::Path;

use idevice::{
    IdeviceError,
    core_device_proxy::CoreDeviceProxy,
    cryptexd::{Cryptex1Assets, install_ddi, installed_ddi},
    rsd::RsdHandshake,
    tss::select_cryptex_build_identity,
};

/// Installs the image from this folder. Returns false if the iPhone already has one.
///
/// Apple signs the image for this one iPhone, which needs an internet connection.
pub async fn install(proxy: CoreDeviceProxy, folder: &Path) -> Result<bool, IdeviceError> {
    let port = proxy.tunnel_info().server_rsd_port;
    let mut tunnel = proxy.create_software_tunnel()?.to_async_handle();
    let mut services = RsdHandshake::new(tunnel.connect(port).await?).await?;
    if installed_ddi(&mut tunnel, &mut services).await?.is_some() {
        return Ok(false);
    }
    let assets = read(folder).await?;
    install_ddi(&mut tunnel, &mut services, &assets).await?;
    Ok(true)
}

/// Reads the files as they are named in the DeveloperDiskImage repository.
async fn read(folder: &Path) -> Result<Cryptex1Assets, IdeviceError> {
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
        assert!(read(&folder).await.is_err());
    }
}
