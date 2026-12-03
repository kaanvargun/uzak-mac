//! Geliştirici test aracı (kullanıcıya gitmez).
//!   oyun_test bilgi  <adres>
//!   oyun_test esle   <adres> <apollo_kullanici:sifre>   (PIN'i Apollo API'sine kendisi verir)
//!   oyun_test liste  <adres>
//!   oyun_test akis   <adres> <uygulama_id> <saniye> <cikti.h264|hevc>
//!   oyun_test aktarma-host   (yerel Apollo -> VDS; diğer komutlar OYUN_AKTARMA=oid:anahtar ile VDS üzerinden gider)
use oyun::{akis::*, ffi, kimlik::Kimlik, nvhttp::Sunucu};
use std::{io::Write, path::PathBuf, time::Duration};

fn klasor() -> PathBuf {
    std::env::var("OYUN_KIMLIK").map(PathBuf::from).unwrap_or_else(|_| PathBuf::from("oyun-kimlik"))
}

fn sunucu_sertifikasi(adres: &str) -> Option<openssl::x509::X509> {
    let p = klasor().join(format!("sunucu-{}.crt", adres.replace(':', "_")));
    openssl::x509::X509::from_pem(&std::fs::read(p).ok()?).ok()
}

fn taban_port() -> u16 {
    std::env::var("OYUN_PORT").ok().and_then(|p| p.parse().ok()).unwrap_or(47989)
}

fn apollo_pin(kimlik_bilgisi: &str, pin: &str) -> Result<String, Box<dyn std::error::Error>> {
    let (k, p) = kimlik_bilgisi.split_once(':').ok_or("kullanici:sifre")?;
    let cerez = oyun::apollo::giris(taban_port(), k, p)?;
    Ok(format!("status={}", oyun::apollo::pin_ver(taban_port(), &cerez, pin, "Uzak")?))
}

struct Dosyaya {
    f: std::fs::File,
    kare: u64,
    bayt: u64,
    ses: u64,
}
impl Dinleyici for Dosyaya {
    fn video_kur(&mut self, bicim: u32, w: u32, h: u32, fps: u32) -> bool {
        println!("video: bicim=0x{bicim:x} {w}x{h}@{fps}");
        true
    }
    fn kare(&mut self, veri: &[u8], idr: bool, no: i32) -> bool {
        self.kare += 1;
        self.bayt += veri.len() as u64;
        if idr {
            println!("IDR kare #{no} ({} bayt)", veri.len());
        }
        self.f.write_all(veri).is_ok()
    }
    fn ses_kur(&mut self, hz: u32, k: u32, _a: u32, _c: u32, n: u32, _m: &[u8]) -> bool {
        println!("ses: {hz} Hz, {k} kanal, {n} ornek/kare");
        true
    }
    fn ses(&mut self, _v: &[u8]) {
        self.ses += 1;
    }
    fn asama(&mut self, a: &str, h: Option<i32>) {
        match h {
            Some(h) => println!("asama BASARISIZ: {a} ({h})"),
            None => println!("asama: {a}"),
        }
    }
    fn baglandi(&mut self) {
        println!("BAGLANDI");
    }
    fn bitti(&mut self, k: i32) {
        println!("bitti: {k}");
    }
}
impl Drop for Dosyaya {
    fn drop(&mut self) {
        println!("toplam: {} kare, {} KB video, {} ses paketi", self.kare, self.bayt / 1024, self.ses);
    }
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let a: Vec<String> = std::env::args().collect();
    let komut = a.get(1).map(|s| s.as_str()).unwrap_or("");
    let adres = a.get(2).cloned().unwrap_or_else(|| "127.0.0.1".into());
    if komut == "aktarma-host" {
        // Yerel Apollo'yu (OYUN_PORT) VDS aktarmasına tüneller; istemci OYUN_AKTARMA=oid:anahtar ile bağlanır.
        let o = oyun::aktarma::host_baslat(oyun::aktarma::SUNUCU, taban_port())?;
        println!("OYUN_AKTARMA={}:{}  (taban {}, genel ip {})", o.oid, o.istemci_anahtar, o.taban, o.genel_ip);
        while !o.kapali() {
            std::thread::sleep(Duration::from_millis(200));
        }
        println!("aktarma oturumu kapandi");
        return Ok(());
    }
    let kimlik = Kimlik::yukle_ya_da_uret(&klasor())?;
    let mut s = Sunucu::yeni(&adres, &kimlik);
    s.http_port = taban_port();
    s.https_port = taban_port() - 5;
    s.sunucu_sertifikasi = sunucu_sertifikasi(&adres);
    if let Ok(v) = std::env::var("OYUN_AKTARMA") {
        // Sertifika dosyası yine <adres> adıyla aranır; bağlantı VDS'teki oturum bloğuna gider.
        let (oid, anahtar) = v.split_once(':').ok_or("OYUN_AKTARMA=oid:anahtar")?;
        let b = oyun::aktarma::talep(oyun::aktarma::SUNUCU, oid, anahtar)?;
        println!("aktarma: {} taban {b}", oyun::aktarma::SUNUCU);
        s.adres = oyun::aktarma::SUNUCU.into();
        s.http_port = b;
        s.https_port = b - 5;
        s.port_kaydirma = b as i32 - taban_port() as i32;
    }
    if let Ok(b) = std::env::var("OYUN_TUNEL") {
        // P2P tüneli (libs/oyun_tunel, tunel_test apollo): yerel taklit blok 127.0.0.1:B.
        let b: u16 = b.parse()?;
        s.http_port = b;
        s.https_port = b - 5;
        s.port_kaydirma = b as i32 - taban_port() as i32;
    }
    let bilgi = s.bilgi()?;
    match komut {
        "bilgi" => println!("{bilgi:#?}"),
        "esle" => {
            let kb = a.get(3).ok_or("apollo kullanici:sifre gerekli")?.clone();
            let pin = format!("{:04}", rand::random::<u16>() % 10000);
            let p2 = pin.clone();
            let t = std::thread::spawn(move || {
                std::thread::sleep(Duration::from_millis(1500));
                match apollo_pin(&kb, &p2) {
                    Ok(y) => println!("apollo /api/pin: {}", y.lines().last().unwrap_or("")),
                    Err(e) => println!("apollo /api/pin hata: {e}"),
                }
            });
            s.eslestir(&pin, bilgi.ana_surum())?;
            let _ = t.join();
            let c = s.sunucu_sertifikasi.as_ref().unwrap().to_pem()?;
            std::fs::write(klasor().join(format!("sunucu-{}.crt", adres.replace(':', "_"))), c)?;
            println!("ESLESTI. eslesmis={}", s.bilgi()?.eslesmis);
        }
        "liste" => {
            for u in s.uygulamalar()? {
                println!("{:>12}  {}{}", u.id, u.ad, if u.hdr { " [HDR]" } else { "" });
            }
        }
        "akis" => {
            let id: u32 = a.get(3).ok_or("uygulama_id")?.parse()?;
            let sn: u64 = a.get(4).map(|x| x.parse()).transpose()?.unwrap_or(10);
            let cikti = a.get(5).cloned().unwrap_or_else(|| "akis.h264".into());
            let bicim = if cikti.ends_with(".hevc") { ffi::VIDEO_FORMAT_H265 } else { ffi::VIDEO_FORMAT_H264 };
            let d = Box::new(Dosyaya { f: std::fs::File::create(&cikti)?, kare: 0, bayt: 0, ses: 0 });
            // OYUN_AYAR=genislik,yukseklik,fps,kbps (varsayılan 1280,720,60,10000)
            let v: Vec<u32> = std::env::var("OYUN_AYAR")
                .unwrap_or_else(|_| "1280,720,60,10000".into())
                .split(',')
                .filter_map(|x| x.parse().ok())
                .collect();
            let v = if v.len() == 4 { v } else { vec![1280, 720, 60, 10000] };
            let ayar = AkisAyari {
                uygulama_id: id,
                genislik: v[0],
                yukseklik: v[1],
                fps: v[2],
                bit_hizi_kbps: v[3],
                uzak_ag: s.port_kaydirma != 0,
                video_bicimleri: bicim,
                ses_yerelde_cal: true,
            };
            let akis = Akis::baslat(&s, &bilgi, &ayar, d)?;
            std::thread::sleep(Duration::from_secs(sn));
            drop(akis);
            s.kapat()?;
        }
        _ => println!("komutlar: bilgi | esle | liste | akis | aktarma-host"),
    }
    Ok(())
}
