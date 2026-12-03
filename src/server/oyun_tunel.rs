//! Uzak: oyun modu P2P tüneli, host tarafı. Teklif onaylı oturumun içinden gelir; tünel
//! DataChannel'lardan gelenleri 127.0.0.1'deki Apollo'ya iletir (libs/oyun_tunel).
use base::message_proto::{Message, Misc, OyunTunel};
use hbb_common::{config, log};
use oyun_tunel::{Gonder, Sinyal, SinyalTx};
use std::{
    collections::HashMap,
    sync::{Arc, Mutex},
    time::{Duration, Instant},
};

lazy_static::lazy_static! {
    // Tünel kimliği -> istemci adaylarının kanalı. Bağlantıya değil kimliğe bağlı: sinyal sırasında
    // oturum relay'den P2P'ye geçebilir.
    static ref TUNELLER: Mutex<HashMap<String, (SinyalTx, Instant)>> = Default::default();
}

const AZAMI_KURULUM: usize = 4;

fn mesaj(t: OyunTunel) -> Message {
    let mut misc = Misc::new();
    misc.set_oyun_tunel(t);
    let mut msg = Message::new();
    msg.set_misc(misc);
    msg
}

fn tikanmasiz() -> bool {
    let k = config::keys::OPTION_ALLOW_WEBRTC_CC;
    !config::option2bool(k, &config::Config::get_option(k))
}

pub fn isle<F>(t: OyunTunel, gonder: F)
where
    F: Fn(Message) + Send + Sync + 'static,
{
    let mut tuneller = TUNELLER.lock().unwrap();
    tuneller.retain(|_, (tx, an)| !tx.is_closed() && an.elapsed() < Duration::from_secs(30));
    if !t.aday.is_empty() {
        if let Some((tx, _)) = tuneller.get(&t.kimlik) {
            tx.send(Sinyal::Aday(t.aday)).ok();
        }
        return;
    }
    if t.teklif.is_empty() || t.kimlik.is_empty() || tuneller.len() >= AZAMI_KURULUM {
        return;
    }
    let kimlik = t.kimlik.clone();
    let g: Gonder = Arc::new(move |s| {
        let mut c = OyunTunel {
            kimlik: kimlik.clone(),
            ..Default::default()
        };
        match s {
            Sinyal::Cevap(x) => c.cevap = x,
            Sinyal::Aday(x) => c.aday = x,
            Sinyal::Hata(x) => c.hata = x,
            Sinyal::Teklif(_) => return,
        }
        gonder(mesaj(c));
    });
    match oyun_tunel::host_kur(
        t.teklif,
        g,
        crate::platform::oyun_host::TABAN_PORT,
        tikanmasiz(),
    ) {
        Ok(tx) => {
            log::info!("oyun tunel (host): teklif alindi");
            tuneller.insert(t.kimlik, (tx, Instant::now()));
        }
        Err(e) => log::warn!("oyun tunel (host): {e}"),
    }
}
