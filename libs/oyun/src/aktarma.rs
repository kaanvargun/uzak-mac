//! VDS aktarması (src/oyun-aktarma): iki taraf da NAT arkasındayken Moonlight trafiği VDS
//! üzerinden gider. Host Apollo'nun portlarını VDS'teki oturum bloğuna tüneller; istemci
//! oturumu bir kez sahiplenip Moonlight'ı o bloğa bağlar (port farkı = blok tabanı - Apollo tabanı).
use crate::{Hata, Sonuc};
use std::{
    io::{Read, Write},
    net::{Shutdown, SocketAddr, TcpStream, ToSocketAddrs, UdpSocket},
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc,
    },
    thread,
    time::{Duration, SystemTime, UNIX_EPOCH},
};

// Alan adı (DNS-only A kaydı, VPS 2.24.152.113). Host bir kez çözer, istemciye IP gönderir.
pub const SUNUCU: &str = "id.vargun.net";
pub const KONTROL_PORT: u16 = 30999;
const SIR: &[u8] = b"b879a5b202786257cf62c99c86cf8d11798bec1f3351079f";
const UDP_OFS: [u8; 3] = [9, 10, 11];
const HOST_UDP_OFS: u16 = 15;
const KAYIT: u8 = 0xFF;

fn hata(m: impl Into<String>) -> Hata {
    Hata::Io(std::io::Error::new(std::io::ErrorKind::Other, m.into()))
}

fn adres(sunucu: &str, port: u16) -> Sonuc<SocketAddr> {
    (sunucu, port).to_socket_addrs()?.next().ok_or_else(|| hata("aktarma adresi cozulemedi"))
}

fn satir_oku(s: &mut TcpStream) -> Sonuc<String> {
    let mut v = Vec::with_capacity(128);
    let mut b = [0u8; 1];
    loop {
        match s.read(&mut b)? {
            0 => return Err(hata("aktarma baglantisi kapandi")),
            _ if b[0] == b'\n' => break,
            _ => {
                v.push(b[0]);
                if v.len() > 512 {
                    return Err(hata("aktarma satiri cok uzun"));
                }
            }
        }
    }
    Ok(String::from_utf8_lossy(&v).trim_end_matches('\r').to_owned())
}

fn hex(b: &[u8]) -> String {
    b.iter().map(|x| format!("{x:02x}")).collect()
}

fn tampon_buyut(s: &UdpSocket) {
    let r = socket2::SockRef::from(s);
    r.set_recv_buffer_size(4 << 20).ok();
    r.set_send_buffer_size(4 << 20).ok();
}

fn gecici(e: &std::io::Error) -> bool {
    matches!(
        e.kind(),
        std::io::ErrorKind::WouldBlock | std::io::ErrorKind::TimedOut | std::io::ErrorKind::ConnectionReset
    )
}

/// Host tarafında açık aktarma oturumu. İstemciye `oid`, `istemci_anahtar` ve `taban` gider.
pub struct HostOturumu {
    pub sunucu: String,
    pub oid: String,
    pub taban: u16,
    pub istemci_anahtar: String,
    /// Host'un VDS'ten görünen genel IP'si (doğrudan bağlantı denemesi için).
    pub genel_ip: String,
    kapali: Arc<AtomicBool>,
}

impl HostOturumu {
    pub fn kapali(&self) -> bool {
        self.kapali.load(Ordering::Relaxed)
    }
    pub fn kapat(&self) {
        self.kapali.store(true, Ordering::Relaxed);
    }
}

/// VDS'te oturum açar ve trafiği 127.0.0.1'deki Apollo'ya (taban `apollo_taban`) iletir.
/// Oturum VDS kapatana (talep/boşta zaman aşımı) ya da `kapat` çağrılana kadar arka planda sürer.
pub fn host_baslat(sunucu: &str, apollo_taban: u16) -> Sonuc<HostOturumu> {
    // Alan adı bir kez çözülür; oturum ve istemciye giden adres IP olur (rtsp://IP:port, eski istemcilerle uyumlu).
    let kontrol = adres(sunucu, KONTROL_PORT)?;
    let ip = kontrol.ip().to_string();
    let sunucu: &str = &ip;
    // Kısa zaman aşımları: host bu cevabı istemcinin ilk oyun isteğine yetiştirmeli.
    let mut k = TcpStream::connect_timeout(&kontrol, Duration::from_secs(3))?;
    k.set_nodelay(true).ok();
    k.set_read_timeout(Some(Duration::from_secs(5)))?;
    let ts = SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0);
    let mut n = [0u8; 16];
    openssl::rand::rand_bytes(&mut n)?;
    let nonce = hex(&n);
    let mesaj = format!("OLUSTUR {ts} {nonce}");
    let anahtar = openssl::pkey::PKey::hmac(SIR)?;
    let mut imza = openssl::sign::Signer::new(openssl::hash::MessageDigest::sha256(), &anahtar)?;
    imza.update(mesaj.as_bytes())?;
    let mac = hex(&imza.sign_to_vec()?);
    k.write_all(format!("{mesaj} {mac}\n").as_bytes())?;
    let cevap = satir_oku(&mut k)?;
    let p: Vec<&str> = cevap.split(' ').collect();
    let ["TAMAM", oid, taban, host_anahtar, istemci_anahtar, genel_ip] = p.as_slice() else {
        return Err(hata(format!("aktarma reddetti: {cevap}")));
    };
    let taban: u16 = taban.parse().map_err(|_| hata("aktarma tabani bozuk"))?;
    let host_anahtar_ham = hex_coz(host_anahtar).ok_or_else(|| hata("aktarma anahtari bozuk"))?;
    let kapali = Arc::new(AtomicBool::new(false));

    let u = Arc::new(UdpSocket::bind("0.0.0.0:0")?);
    u.connect(adres(sunucu, taban + HOST_UDP_OFS)?)?;
    u.set_read_timeout(Some(Duration::from_secs(1)))?;
    tampon_buyut(&u);
    let mut yereller = Vec::new();
    for ofs in UDP_OFS {
        let l = UdpSocket::bind("127.0.0.1:0")?;
        l.connect(("127.0.0.1", apollo_taban + ofs as u16))?;
        l.set_read_timeout(Some(Duration::from_secs(1)))?;
        tampon_buyut(&l);
        yereller.push(Arc::new(l));
    }

    // Kayıt + NAT canlı tutma.
    {
        let (u, kapali) = (u.clone(), kapali.clone());
        let mut kayit = vec![KAYIT];
        kayit.extend_from_slice(&host_anahtar_ham);
        thread::spawn(move || {
            let mut i = 0u32;
            while !kapali.load(Ordering::Relaxed) {
                u.send(&kayit).ok();
                thread::sleep(Duration::from_millis(if i < 5 { 200 } else { 2000 }));
                i += 1;
            }
        });
    }
    // VDS -> Apollo
    {
        let (u, kapali, yereller) = (u.clone(), kapali.clone(), yereller.clone());
        thread::spawn(move || {
            let mut buf = [0u8; 2048];
            while !kapali.load(Ordering::Relaxed) {
                let n = match u.recv(&mut buf) {
                    Ok(n) => n,
                    Err(e) if gecici(&e) => continue,
                    Err(_) => break,
                };
                if n < 2 {
                    continue;
                }
                if let Some(i) = UDP_OFS.iter().position(|x| *x == buf[0]) {
                    yereller[i].send(&buf[1..n]).ok();
                }
            }
        });
    }
    // Apollo -> VDS (video/kontrol/ses): yük 1 bayt ön ekle tek kopyada gider.
    for (i, l) in yereller.iter().enumerate() {
        let (u, kapali, l) = (u.clone(), kapali.clone(), l.clone());
        thread::spawn(move || {
            let mut buf = [0u8; 2048];
            buf[0] = UDP_OFS[i];
            while !kapali.load(Ordering::Relaxed) {
                let n = match l.recv(&mut buf[1..]) {
                    Ok(n) => n,
                    Err(e) if gecici(&e) => continue,
                    Err(_) => break,
                };
                u.send(&buf[..n + 1]).ok();
            }
        });
    }
    // Kontrol: yeni TCP akışları + canlılık.
    {
        let mut yazici = k.try_clone()?;
        let kapali2 = kapali.clone();
        thread::spawn(move || {
            while !kapali2.load(Ordering::Relaxed) {
                for _ in 0..20 {
                    thread::sleep(Duration::from_secs(1));
                    if kapali2.load(Ordering::Relaxed) {
                        break;
                    }
                }
                if yazici.write_all(b"P\n").is_err() {
                    break;
                }
            }
            yazici.shutdown(Shutdown::Both).ok();
        });
    }
    {
        let (kapali, sunucu, oid, host_anahtar) =
            (kapali.clone(), sunucu.to_owned(), oid.to_string(), host_anahtar.to_string());
        k.set_read_timeout(None)?;
        thread::spawn(move || {
            while let Ok(satir) = satir_oku(&mut k) {
                let p: Vec<&str> = satir.split(' ').collect();
                if let ["TCP", sid, ofs] = p.as_slice() {
                    // Yalnız Apollo'nun TCP portları (https, http, rtsp): sunucu başka yerel porta yönlendiremesin.
                    let Ok(ofs @ (-5 | 0 | 21)) = ofs.parse::<i32>() else { continue };
                    let port = (apollo_taban as i32 + ofs) as u16;
                    let veri = format!("VERI {oid} {sid} {host_anahtar}\n");
                    let sunucu = sunucu.clone();
                    thread::spawn(move || {
                        if let Err(e) = tcp_ekle(&sunucu, &veri, port) {
                            log::debug!("aktarma tcp akisi: {e}");
                        }
                    });
                }
            }
            log::info!("aktarma oturumu {oid} kapandi");
            kapali.store(true, Ordering::Relaxed);
        });
    }
    log::info!("aktarma oturumu {oid} acildi: {sunucu} taban {taban}");
    Ok(HostOturumu {
        sunucu: sunucu.to_owned(),
        oid: oid.to_string(),
        taban,
        istemci_anahtar: istemci_anahtar.to_string(),
        genel_ip: genel_ip.to_string(),
        kapali,
    })
}

fn hex_coz(s: &str) -> Option<Vec<u8>> {
    (0..s.len()).step_by(2).map(|i| u8::from_str_radix(s.get(i..i + 2)?, 16).ok()).collect()
}

fn tcp_ekle(sunucu: &str, veri: &str, port: u16) -> Sonuc<()> {
    let yerel = TcpStream::connect_timeout(&SocketAddr::from(([127, 0, 0, 1], port)), Duration::from_secs(3))?;
    let mut uzak = TcpStream::connect_timeout(&adres(sunucu, KONTROL_PORT)?, Duration::from_secs(5))?;
    yerel.set_nodelay(true).ok();
    uzak.set_nodelay(true).ok();
    uzak.write_all(veri.as_bytes())?;
    let (y2, u2) = (yerel.try_clone()?, uzak.try_clone()?);
    let t = thread::spawn(move || ekle(y2, u2));
    ekle(uzak, yerel);
    t.join().ok();
    Ok(())
}

fn ekle(mut kaynak: TcpStream, mut hedef: TcpStream) {
    std::io::copy(&mut kaynak, &mut hedef).ok();
    hedef.shutdown(Shutdown::Write).ok();
    kaynak.shutdown(Shutdown::Read).ok();
}

/// İstemci: oturumu sahiplenir (tek kullanımlık). Dönen değer VDS'teki blok tabanı.
pub fn talep(sunucu: &str, oid: &str, anahtar: &str) -> Sonuc<u16> {
    let mut s = TcpStream::connect_timeout(&adres(sunucu, KONTROL_PORT)?, Duration::from_secs(5))?;
    s.set_read_timeout(Some(Duration::from_secs(10)))?;
    s.write_all(format!("TALEP {oid} {anahtar}\n").as_bytes())?;
    let c = satir_oku(&mut s)?;
    match c.split_once(' ') {
        Some(("TAMAM", t)) => t.parse().map_err(|_| hata("aktarma tabani bozuk")),
        _ => Err(hata(format!("aktarma talebi reddedildi: {c}"))),
    }
}
