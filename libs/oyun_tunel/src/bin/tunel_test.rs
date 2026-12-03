//! Yerel ölçüm: istemci ve host tüneli aynı süreçte, sahte Apollo'ya karşı.
//! `tunel_test [mbit...]` -> her hız için 8 sn host->istemci video (1100 B paket) + TCP yankı.
use oyun_tunel::{host_kur, istemci_kur, kanal, Gonder, Sinyal, SinyalTx};
use std::{
    io::{Read, Write},
    net::{TcpListener, TcpStream, UdpSocket},
    sync::{Arc, Mutex},
    thread,
    time::{Duration, Instant},
};

const A: u16 = 51000;
const PAKET: usize = 1100;

/// `tunel_test apollo <taban> [sn]`: iki uç aynı süreçte, host ucu gerçek Apollo'ya; B yazılır,
/// `sn` saniye açık kalır (oyun_test OYUN_TUNEL=B ile bağlanır).
fn apollo(taban: u16, sn: u64) -> Result<(), String> {
    let tunel = kur(taban)?;
    println!("OYUN_TUNEL={}", tunel.taban);
    thread::sleep(Duration::from_secs(sn));
    tunel.kapat();
    Ok(())
}

fn kur(taban: u16) -> Result<oyun_tunel::Istemci, String> {
    let (istemci_tx, istemci_rx) = kanal();
    let host: Arc<Mutex<Option<SinyalTx>>> = Default::default();
    let host_gonder: Gonder = Arc::new(move |s| {
        istemci_tx.send(s).ok();
    });
    let istemci_gonder: Gonder = {
        let host = host.clone();
        Arc::new(move |s| match s {
            Sinyal::Teklif(t) => match host_kur(t, host_gonder.clone(), taban, true) {
                Ok(tx) => *host.lock().unwrap() = Some(tx),
                Err(e) => eprintln!("host_kur: {e}"),
            },
            s => {
                if let Some(tx) = host.lock().unwrap().as_ref() {
                    tx.send(s).ok();
                }
            }
        })
    };
    istemci_kur(istemci_gonder, istemci_rx, true, Duration::from_secs(10))
}

struct Yazici;
impl log::Log for Yazici {
    fn enabled(&self, m: &log::Metadata) -> bool {
        m.level() <= log::Level::Info && m.target().starts_with("oyun_tunel")
    }
    fn log(&self, r: &log::Record) {
        if self.enabled(r.metadata()) {
            eprintln!("[{}] {}", r.level(), r.args());
        }
    }
    fn flush(&self) {}
}

fn main() -> Result<(), String> {
    log::set_logger(&Yazici).ok();
    log::set_max_level(log::LevelFilter::Info);
    let a: Vec<String> = std::env::args().collect();
    if a.get(1).map(String::as_str) == Some("apollo") {
        let taban = a.get(2).and_then(|x| x.parse().ok()).unwrap_or(47989);
        let sn = a.get(3).and_then(|x| x.parse().ok()).unwrap_or(120);
        return apollo(taban, sn);
    }
    let hizlar: Vec<u32> = std::env::args().skip(1).filter_map(|a| a.parse().ok()).collect();
    let hizlar = if hizlar.is_empty() { vec![20, 50, 100] } else { hizlar };

    // Sahte Apollo: TCP yankı (taban) + video UDP (taban+9).
    let l = TcpListener::bind(("127.0.0.1", A)).map_err(|e| e.to_string())?;
    thread::spawn(move || {
        for s in l.incoming().flatten() {
            thread::spawn(move || {
                let mut s = s;
                let mut b = [0u8; 65536];
                while let Ok(n) = s.read(&mut b) {
                    if n == 0 || s.write_all(&b[..n]).is_err() {
                        break;
                    }
                }
            });
        }
    });
    let video = UdpSocket::bind(("127.0.0.1", A + 9)).map_err(|e| e.to_string())?;

    let t0 = Instant::now();
    let tunel = kur(A)?;
    println!("tunel kuruldu: {:?}, taban {}", t0.elapsed(), tunel.taban);
    let b = tunel.taban;

    // TCP yankı 2 MB.
    {
        let mut s = TcpStream::connect(("127.0.0.1", b)).map_err(|e| e.to_string())?;
        let veri: Vec<u8> = (0..2 << 20).map(|i| (i % 251) as u8).collect();
        let t = Instant::now();
        let mut s2 = s.try_clone().map_err(|e| e.to_string())?;
        let v2 = veri.clone();
        let yazan = thread::spawn(move || s2.write_all(&v2).ok());
        let mut geri = vec![0u8; veri.len()];
        s.read_exact(&mut geri).map_err(|e| e.to_string())?;
        yazan.join().ok();
        println!("tcp yanki 2 MB: {:?}, dogru: {}", t.elapsed(), geri == veri);
    }

    let moonlight = UdpSocket::bind("127.0.0.1:0").map_err(|e| e.to_string())?;
    moonlight.set_read_timeout(Some(Duration::from_millis(200))).ok();
    for mbit in hizlar {
        moonlight.send_to(b"ping", ("127.0.0.1", b + 9)).map_err(|e| e.to_string())?;
        video.set_read_timeout(Some(Duration::from_secs(3))).ok();
        let mut buf = [0u8; 2048];
        let (_, kaynak) = video.recv_from(&mut buf).map_err(|e| format!("ping gelmedi: {e}"))?;
        let gonderen = {
            let video = video.try_clone().map_err(|e| e.to_string())?;
            thread::spawn(move || {
                let paket = vec![0xAB; PAKET];
                let saniyede = (mbit as f64 * 1e6 / 8.0 / PAKET as f64) as u64;
                let t = Instant::now();
                let mut gonderilen = 0u64;
                while t.elapsed() < Duration::from_secs(8) {
                    let hedef = (t.elapsed().as_secs_f64() * saniyede as f64) as u64;
                    while gonderilen < hedef {
                        video.send_to(&paket, kaynak).ok();
                        gonderilen += 1;
                    }
                    thread::sleep(Duration::from_micros(500));
                }
                gonderilen
            })
        };
        let t = Instant::now();
        let (mut alinan, mut bayt) = (0u64, 0u64);
        let mut son = Instant::now();
        while son.elapsed() < Duration::from_millis(1500) || t.elapsed() < Duration::from_secs(1) {
            if let Ok((n, _)) = moonlight.recv_from(&mut buf) {
                alinan += 1;
                bayt += n as u64;
                son = Instant::now();
            }
        }
        let gonderilen = gonderen.join().unwrap_or(0);
        let sure = (son - t).as_secs_f64().max(0.001);
        println!(
            "{mbit} Mbit: gonderilen {gonderilen}, alinan {alinan} (kayip %{:.2}), {:.1} Mbit/s",
            100.0 * (gonderilen.saturating_sub(alinan)) as f64 / gonderilen.max(1) as f64,
            bayt as f64 * 8.0 / sure / 1e6
        );
    }
    tunel.kapat();
    thread::sleep(Duration::from_millis(300));
    Ok(())
}
