//! Uzak: oyun modu otomatik eşleştirme, host tarafı. İstemci RustDesk kanalı üzerinden
//! PIN yollar; host onu yerel Apollo'ya verir. Kullanıcı PIN görmez.
use base::message_proto::{OyunCevap, OyunIstek};

#[cfg(windows)]
fn lan_adresleri() -> Vec<String> {
    let mut v: Vec<String> = Vec::new();
    // Önce varsayılan rotanın arayüzü.
    if let Ok(s) = std::net::UdpSocket::bind("0.0.0.0:0") {
        if s.connect("8.8.8.8:80").is_ok() {
            if let Ok(a) = s.local_addr() {
                v.push(a.ip().to_string());
            }
        }
    }
    for i in default_net::get_interfaces() {
        for a in &i.ipv4 {
            let ip = a.addr;
            if !ip.is_loopback() && !ip.is_link_local() && !v.contains(&ip.to_string()) {
                v.push(ip.to_string());
            }
        }
    }
    v
}

#[cfg(windows)]
lazy_static::lazy_static! {
    static ref AKTARMA: std::sync::Mutex<Option<oyun::aktarma::HostOturumu>> = Default::default();
}

/// Apollo uniqueid'si (sunshine_state.json -> root.uniqueid).
#[cfg(windows)]
fn benzersiz() -> String {
    let yol = crate::platform::oyun_host::klasor().join("sunshine_state.json");
    std::fs::read(yol)
        .ok()
        .and_then(|b| serde_json::from_slice::<serde_json::Value>(&b).ok())
        .and_then(|v| v["root"]["uniqueid"].as_str().map(str::to_owned))
        .unwrap_or_default()
}

/// Doğrudan bağlantı olmazsa istemci VDS aktarmasını kullanır: oturumu şimdiden aç.
/// Önceki (artık kullanılmayacak) oturum kapatılır.
#[cfg(windows)]
fn aktarma_ekle(c: &mut OyunCevap) {
    use crate::platform::oyun_host;
    c.benzersiz = benzersiz();
    if let Some((w, h, hz)) = crate::client::oyun_modu::birincil_ekran() {
        (c.ekran_genislik, c.ekran_yukseklik, c.ekran_hz) = (w, h, hz);
    }
    let mut eski = AKTARMA.lock().unwrap();
    if let Some(o) = eski.take() {
        o.kapat();
    }
    match oyun::aktarma::host_baslat(oyun::aktarma::SUNUCU, oyun_host::TABAN_PORT) {
        Ok(o) => {
            if !o.genel_ip.is_empty() && !c.adresler.contains(&o.genel_ip) {
                c.adresler.push(o.genel_ip.clone());
            }
            c.aktarma_adres = o.sunucu.clone();
            c.aktarma_oturum = o.oid.clone();
            c.aktarma_anahtar = o.istemci_anahtar.clone();
            *eski = Some(o);
        }
        Err(e) => hbb_common::log::warn!("oyun aktarma oturumu acilamadi: {e}"),
    }
}

/// Engelleyici: PIN verilecekse Apollo'da bekleyen isteği ~15 sn boyunca dener.
pub fn isle(istek: OyunIstek) -> OyunCevap {
    let mut c = OyunCevap { pin: istek.pin.clone(), ..Default::default() };
    #[cfg(windows)]
    {
        use crate::platform::oyun_host;
        c.port = oyun_host::TABAN_PORT as u32;
        c.tunel = true;
        c.adresler = lan_adresleri();
        let Some(sifre) = oyun_host::web_sifre() else {
            c.hata = "oyun sunucusu kurulu degil".into();
            return c;
        };
        if istek.pin.is_empty() {
            aktarma_ekle(&mut c);
            return c;
        }
        if istek.pin.len() != 4 || !istek.pin.chars().all(|x| x.is_ascii_digit()) {
            c.hata = "gecersiz PIN".into();
            return c;
        }
        let bitis = std::time::Instant::now() + std::time::Duration::from_secs(15);
        let mut cerez: Option<String> = None;
        let mut son_hata = String::from("istemci istegi gelmedi");
        while std::time::Instant::now() < bitis {
            if cerez.is_none() {
                match oyun::apollo::giris(oyun_host::TABAN_PORT, oyun_host::WEB_KULLANICI, &sifre) {
                    Ok(k) => cerez = Some(k),
                    Err(e) => son_hata = e.to_string(),
                }
            }
            if let Some(k) = &cerez {
                match oyun::apollo::pin_ver(oyun_host::TABAN_PORT, k, &istek.pin, "Uzak") {
                    Ok(true) => {
                        c.pin_verildi = true;
                        return c;
                    }
                    Ok(false) => {}
                    Err(e) => {
                        son_hata = e.to_string();
                        cerez = None;
                    }
                }
            }
            std::thread::sleep(std::time::Duration::from_millis(500));
        }
        c.hata = son_hata;
    }
    #[cfg(not(windows))]
    {
        c.hata = "bu cihaz oyun modunda host olamaz".into();
    }
    c
}
