//! The direct route: how an app reaches the lockdownd of the iPhone it runs on.
//!
//! iOS refuses an ordinary connection to lockdownd's port, and lockdownd hangs up on
//! a loopback address. Both accept an IPv6 socket that is tied to the loopback
//! interface but goes from the iPhone's own Wi-Fi address to that same address,
//! written as an IPv4-mapped one (::ffff:a.b.c.d).

use std::{fmt, future::Future, io, net::{Ipv4Addr, SocketAddr}, pin::Pin};

use idevice::{Idevice, IdeviceError, pairing_file::PairingFile, provider::IdeviceProvider};
use nix::ifaddrs::getifaddrs;
use socket2::{Domain, Protocol, Socket, Type};
use tokio::net::{TcpSocket, TcpStream};

/// Interfaces with an address lockdownd accepts, best first: Wi-Fi, then the bridge
/// iOS creates for Personal Hotspot. Mobile data and Airplane Mode have none.
const INTERFACES: [&str; 2] = ["en0", "bridge100"];

/// The iPhone's own address on the best interface, with that interface's name.
pub fn own_address() -> Option<(&'static str, Ipv4Addr)> {
    let addresses: Vec<_> = getifaddrs()
        .ok()?
        .filter_map(|i| Some((i.interface_name, i.address?.as_sockaddr_in()?.ip())))
        .collect();
    best_address(&addresses)
}

fn best_address(addresses: &[(String, Ipv4Addr)]) -> Option<(&'static str, Ipv4Addr)> {
    INTERFACES.iter().find_map(|wanted| {
        addresses
            .iter()
            .find(|(name, address)| name == wanted && !address.is_link_local())
            .map(|(_, address)| (*wanted, *address))
    })
}

/// This iPhone, reached over the direct route.
pub struct ThisDevice {
    pub address: Ipv4Addr,
    pub record: PairingFile,
}

/// Leaves out the pairing record, which contains private keys.
impl fmt::Debug for ThisDevice {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("ThisDevice").finish_non_exhaustive()
    }
}

impl IdeviceProvider for ThisDevice {
    fn connect(
        &self,
        port: u16,
    ) -> Pin<Box<dyn Future<Output = Result<Idevice, IdeviceError>> + Send>> {
        let address = self.address;
        Box::pin(async move {
            let stream = open(address, port).await?;
            Ok(Idevice::new(Box::new(stream), "PearPort"))
        })
    }

    fn label(&self) -> &str {
        "PearPort"
    }

    fn get_pairing_file(
        &self,
    ) -> Pin<Box<dyn Future<Output = Result<PairingFile, IdeviceError>> + Send>> {
        let record = self.record.clone();
        Box::pin(async move { Ok(record) })
    }
}

async fn open(address: Ipv4Addr, port: u16) -> io::Result<TcpStream> {
    let socket = Socket::new(Domain::IPV6, Type::STREAM, Some(Protocol::TCP))?;
    socket.set_only_v6(false)?;
    #[cfg(target_vendor = "apple")]
    socket.bind_device_by_index_v6(std::num::NonZeroU32::new(nix::net::if_::if_nametoindex("lo0")?))?;

    let own = address.to_ipv6_mapped();
    socket.bind(&SocketAddr::from((own, 0)).into())?;
    socket.set_tcp_nodelay(true)?;
    socket.set_nonblocking(true)?;
    TcpSocket::from_std_stream(socket.into())
        .connect(SocketAddr::from((own, port)))
        .await
}

#[cfg(test)]
mod tests {
    use super::*;

    fn address(name: &str, ip: [u8; 4]) -> (String, Ipv4Addr) {
        (name.into(), ip.into())
    }

    #[test]
    fn prefers_wifi_over_hotspot() {
        let found = best_address(&[
            address("lo0", [127, 0, 0, 1]),
            address("pdp_ip0", [10, 84, 156, 252]),
            address("bridge100", [172, 20, 10, 1]),
            address("en0", [192, 168, 1, 20]),
        ]);
        assert_eq!(found, Some(("en0", Ipv4Addr::new(192, 168, 1, 20))));
    }

    #[test]
    fn ignores_addresses_lockdownd_refuses() {
        let found = best_address(&[
            address("lo0", [127, 0, 0, 1]),
            address("pdp_ip0", [10, 84, 156, 252]),
            address("en0", [169, 254, 7, 7]),
        ]);
        assert_eq!(found, None);
    }

    #[tokio::test]
    async fn connects_from_and_to_the_same_address() {
        let server = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let port = server.local_addr().unwrap().port();
        let (client, accepted) =
            tokio::join!(open(Ipv4Addr::LOCALHOST, port), server.accept());
        assert!(client.is_ok());
        assert_eq!(accepted.unwrap().1.ip(), Ipv4Addr::LOCALHOST);
    }
}
