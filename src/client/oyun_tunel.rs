//! Uzak: oyun modu P2P tüneli, istemci tarafı. Doğrudan bağlantı olmazsa VDS'ten önce denenir;
//! sinyal oturumun kendi kanalından gider. Kapatmak için LocalConfig "uzak-oyun-tunel" = "N".
use base::message_proto::OyunTunel;
use hbb_common::config::{self, LocalConfig};
use oyun_tunel::{Gonder, Istemci, Sinyal, SinyalTx};
use std::{
    collections::HashMap,
    sync::{Arc, Mutex},
    time::Duration,
};

type SinyalYolu = Arc<dyn Fn(OyunTunel) + Send + Sync>;

lazy_static::lazy_static! {
    // Oturum kimliği -> host'a OyunTunel yollayan kanal.
    static ref YOLLAR: Mutex<HashMap<String, SinyalYolu>> = Default::default();
    // Kurulmakta olan tünel kimliği -> host'tan gelen sinyalin kanalı.
    static ref GELEN: Mutex<HashMap<String, SinyalTx>> = Default::default();
    // Açık tünel (tek oyun akışı olduğu için tek).
    static ref TUNEL: Mutex<Option<(String, Istemci)>> = Default::default();
}

const KURULUM_SURESI: Duration = Duration::from_secs(5);

pub fn yol_kaydet(id: &str, yol: SinyalYolu) {
    YOLLAR.lock().unwrap().insert(id.to_owned(), yol);
}

pub fn oturum_kapandi(id: &str) {
    YOLLAR.lock().unwrap().remove(id);
    let mut t = TUNEL.lock().unwrap();
    if matches!(t.as_ref(), Some((i, _)) if i == id) {
        t.take();
    }
}

/// Tünel açıldı ama Apollo'ya ulaşılamadı: kapat (sinyal yolu kalır).
pub fn kapat() {
    TUNEL.lock().unwrap().take();
}

/// io_loop: host'tan tünel sinyali geldi.
pub fn gelen(t: OyunTunel) {
    let s = if !t.cevap.is_empty() {
        Sinyal::Cevap(t.cevap)
    } else if !t.aday.is_empty() {
        Sinyal::Aday(t.aday)
    } else if !t.hata.is_empty() {
        Sinyal::Hata(t.hata)
    } else {
        return;
    };
    if let Some(tx) = GELEN.lock().unwrap().get(&t.kimlik) {
        tx.send(s).ok();
    }
}

fn tikanmasiz() -> bool {
    let k = config::keys::OPTION_ALLOW_WEBRTC_CC;
    !config::option2bool(k, &config::Config::get_option(k))
}

/// Engelleyici. Tünel kurulursa yerel Apollo taklidinin taban portunu döner; açık tünel
/// oturum kapanana ya da yenisi kurulana kadar yaşar. Zaman aşımında bir kez daha denenir:
/// sinyal oturumun relay'den P2P'ye geçtiği ana denk gelirse host'un cevabı kaybolabilir.
pub fn kur(id: &str) -> Result<u16, String> {
    if LocalConfig::get_option("uzak-oyun-tunel") == "N" {
        return Err("kapali (uzak-oyun-tunel=N)".into());
    }
    match kur_bir(id) {
        Err(e) if e == "zaman asimi" => {
            hbb_common::log::info!("oyun tuneli zaman asimi, bir kez daha deneniyor");
            kur_bir(id)
        }
        r => r,
    }
}

fn kur_bir(id: &str) -> Result<u16, String> {
    let yol = YOLLAR.lock().unwrap().get(id).cloned().ok_or("sinyal yolu yok")?;
    TUNEL.lock().unwrap().take();
    let kimlik: String = (0..16).map(|_| format!("{:02x}", hbb_common::rand::random::<u8>())).collect();
    let (tx, rx) = oyun_tunel::kanal();
    GELEN.lock().unwrap().insert(kimlik.clone(), tx);
    let g: Gonder = {
        let kimlik = kimlik.clone();
        Arc::new(move |s| {
            let mut t = OyunTunel {
                kimlik: kimlik.clone(),
                ..Default::default()
            };
            match s {
                Sinyal::Teklif(x) => t.teklif = x,
                Sinyal::Aday(x) => t.aday = x,
                _ => return,
            }
            yol(t);
        })
    };
    let sonuc = oyun_tunel::istemci_kur(g, rx, tikanmasiz(), KURULUM_SURESI);
    GELEN.lock().unwrap().remove(&kimlik);
    let t = sonuc?;
    let taban = t.taban;
    *TUNEL.lock().unwrap() = Some((id.to_owned(), t));
    Ok(taban)
}
