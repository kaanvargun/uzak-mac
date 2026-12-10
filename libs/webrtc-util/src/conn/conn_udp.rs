use tokio::net::UdpSocket;

use super::*;

// Uzak: Windows reports an ICMP error that answers an earlier `send_to` (port unreachable ->
// WSAECONNRESET 10054, TTL expired -> WSAENETRESET 10052) as the result of the next receive on
// the same socket. The socket itself is fine and the datagrams behind the notice are intact, but
// webrtc-ice's `recv_loop` returns on any receive error, so one such notice left the candidate's
// socket unread for good: the agent kept sending, never heard a STUN check again, and the
// browser dropped the pair when its consent checks went unanswered.
#[cfg(windows)]
fn is_icmp_notice(err: &std::io::Error) -> bool {
    err.kind() == std::io::ErrorKind::ConnectionReset || err.raw_os_error() == Some(10052)
}

#[cfg(not(windows))]
fn is_icmp_notice(_err: &std::io::Error) -> bool {
    false
}

#[async_trait]
impl Conn for UdpSocket {
    async fn connect(&self, addr: SocketAddr) -> Result<()> {
        Ok(self.connect(addr).await?)
    }

    async fn recv(&self, buf: &mut [u8]) -> Result<usize> {
        loop {
            match self.recv(buf).await {
                Err(err) if is_icmp_notice(&err) => continue,
                other => return Ok(other?),
            }
        }
    }

    async fn recv_from(&self, buf: &mut [u8]) -> Result<(usize, SocketAddr)> {
        loop {
            match self.recv_from(buf).await {
                Err(err) if is_icmp_notice(&err) => continue,
                other => return Ok(other?),
            }
        }
    }

    async fn send(&self, buf: &[u8]) -> Result<usize> {
        Ok(self.send(buf).await?)
    }

    async fn send_to(&self, buf: &[u8], target: SocketAddr) -> Result<usize> {
        Ok(self.send_to(buf, target).await?)
    }

    fn local_addr(&self) -> Result<SocketAddr> {
        Ok(self.local_addr()?)
    }

    fn remote_addr(&self) -> Option<SocketAddr> {
        None
    }

    async fn close(&self) -> Result<()> {
        Ok(())
    }

    fn as_any(&self) -> &(dyn std::any::Any + Send + Sync) {
        self
    }
}

#[cfg(all(test, windows))]
mod uzak_test {
    use super::*;

    // A send to a closed port must not make the next receive fail: ICE stops reading the socket
    // on the first receive error.
    #[tokio::test]
    async fn recv_from_survives_port_unreachable() -> Result<()> {
        let a = UdpSocket::bind("127.0.0.1:0").await?;
        let dead = std::net::UdpSocket::bind("127.0.0.1:0")?.local_addr()?;
        let b = UdpSocket::bind("127.0.0.1:0").await?;
        a.send_to(b"x", dead).await?;
        tokio::time::sleep(std::time::Duration::from_millis(200)).await;
        b.send_to(b"hello", a.local_addr()?).await?;

        let mut buf = [0u8; 16];
        let (n, from) = tokio::time::timeout(
            std::time::Duration::from_secs(2),
            Conn::recv_from(&a, &mut buf),
        )
        .await
        .map_err(|_| Error::Other("timed out".to_owned()))??;
        assert_eq!(&buf[..n], b"hello");
        assert_eq!(from, b.local_addr()?);
        Ok(())
    }
}
