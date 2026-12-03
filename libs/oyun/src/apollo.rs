//! Host tarafı: yerel Apollo web API'si (https://127.0.0.1:taban+1, kendinden imzalı).
//! Apollo Basic auth kabul etmez: önce /api/login (çerez), sonra /api/pin.
use crate::{Hata, Sonuc};
use std::{io::Write, time::Duration};

fn post(port: u16, yol: &str, govde: &str, cerez: Option<&str>) -> Sonuc<String> {
    use openssl::ssl::{SslConnector, SslMethod, SslVerifyMode};
    let mut b = SslConnector::builder(SslMethod::tls_client())?;
    b.set_verify(SslVerifyMode::NONE);
    let tcp = std::net::TcpStream::connect_timeout(&(std::net::Ipv4Addr::LOCALHOST, port).into(), Duration::from_secs(3))?;
    tcp.set_read_timeout(Some(Duration::from_secs(10)))?;
    let mut s = b
        .build()
        .configure()?
        .verify_hostname(false)
        .connect("localhost", tcp)
        .map_err(|e| Hata::Ssl(e.to_string()))?;
    let c = cerez.map(|c| format!("Cookie: auth={c}\r\n")).unwrap_or_default();
    write!(
        s,
        "POST {yol} HTTP/1.1\r\nHost: localhost\r\n{c}Content-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{govde}",
        govde.len()
    )?;
    let mut y = Vec::new();
    let _ = std::io::Read::read_to_end(&mut s, &mut y);
    Ok(String::from_utf8_lossy(&y).into_owned())
}

fn json_kacir(s: &str) -> String {
    s.replace('\\', "\\\\").replace('"', "\\\"")
}

/// Giriş yapıp oturum çerezini döner.
pub fn giris(taban_port: u16, kullanici: &str, sifre: &str) -> Sonuc<String> {
    let y = post(
        taban_port + 1,
        "/api/login",
        &format!("{{\"username\":\"{}\",\"password\":\"{}\"}}", json_kacir(kullanici), json_kacir(sifre)),
        None,
    )?;
    y.lines()
        .filter(|l| l.to_ascii_lowercase().starts_with("set-cookie"))
        .find_map(|l| l.split_once("auth="))
        .map(|(_, r)| r.split(';').next().unwrap_or("").to_owned())
        .filter(|c| !c.is_empty())
        .ok_or_else(|| Hata::Http(401, "apollo girisi basarisiz".into()))
}

/// Bekleyen eşleştirme isteğine PIN verir. Apollo bekleyen istek yoksa `false` döner.
pub fn pin_ver(taban_port: u16, cerez: &str, pin: &str, ad: &str) -> Sonuc<bool> {
    let y = post(
        taban_port + 1,
        "/api/pin",
        &format!("{{\"pin\":\"{}\",\"name\":\"{}\"}}", json_kacir(pin), json_kacir(ad)),
        Some(cerez),
    )?;
    let govde = y.split("\r\n\r\n").nth(1).unwrap_or("");
    Ok(govde.replace(' ', "").contains("\"status\":true"))
}
