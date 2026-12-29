//! Apple's developer image, which contains the service that sets the location.

use std::path::Path;

use idevice::{
    IdeviceError,
    core_device_proxy::CoreDeviceProxy,
    cryptexd::{Cryptex1Assets, install_ddi, installed_ddi},
    rsd::RsdHandshake,
    tcp::handle::AdapterHandle,
    tss::select_cryptex_build_identity,
};

/// The files as they are named in the DeveloperDiskImage repository.
pub const FILES: [&str; 5] = [
    "BuildManifest.plist",
    "Image.dmg",
    "Image.dmg.trustcache",
    "Image.dmg.cryptex_info",
    "Image.dmg.root_hash",
];

/// Installs the image from this folder. Returns false if the iPhone already has one.
pub async fn install(proxy: CoreDeviceProxy, folder: &Path) -> Result<bool, IdeviceError> {
    let mut installer = Installer::connect(proxy).await?;
    if installer.is_done().await? {
        return Ok(false);
    }
    installer.install(&read(folder).await?).await?;
    Ok(true)
}

/// The service of iOS that installs the image.
pub struct Installer {
    tunnel: AdapterHandle,
    services: RsdHandshake,
}

impl Installer {
    pub async fn connect(proxy: CoreDeviceProxy) -> Result<Self, IdeviceError> {
        let port = proxy.tunnel_info().server_rsd_port;
        let mut tunnel = proxy.create_software_tunnel()?.to_async_handle();
        let services = RsdHandshake::new(tunnel.connect(port).await?).await?;
        Ok(Self { tunnel, services })
    }

    /// Whether the iPhone already has the image.
    pub async fn is_done(&mut self) -> Result<bool, IdeviceError> {
        Ok(installed_ddi(&mut self.tunnel, &mut self.services).await?.is_some())
    }

    /// Apple signs the image for this one iPhone, which needs an internet connection.
    pub async fn install(&mut self, assets: &Cryptex1Assets) -> Result<(), IdeviceError> {
        install_ddi(&mut self.tunnel, &mut self.services, assets).await?;
        Ok(())
    }
}

async fn read(folder: &Path) -> Result<Cryptex1Assets, IdeviceError> {
    let mut contents = Vec::new();
    for name in FILES {
        contents.push(tokio::fs::read(folder.join(name)).await?);
    }
    assets(contents.try_into().expect("one for each file"))
}

/// Puts the contents together, in the order of `FILES`.
pub fn assets(contents: [Vec<u8>; 5]) -> Result<Cryptex1Assets, IdeviceError> {
    let [manifest, image, trust_cache, info, root_hash] = contents;
    let manifest: plist::Dictionary = plist::from_bytes(&manifest)?;
    let identity = select_cryptex_build_identity(&manifest)?.clone();
    Ok(Cryptex1Assets::from_parts(image, trust_cache, info, root_hash, identity))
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
