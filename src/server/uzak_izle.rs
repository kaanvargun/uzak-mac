//! Uzak: "Ekranımı paylaş" izle modu. Host arayüzü rastgele bir paylaşım kodu üretip
//! `uzak-izle` ayarına yazar; linki açan izleyici LoginRequest.uzak_izle'de
//! hex(sha256(kod + challenge)) gönderir. Kabul edilen oturum yalnız görüntü ve ses alır:
//! giriş, pano, dosya, çözünürlük, oyun modu yok; gelen mesajlar beyaz listeden geçer.
use std::{
    collections::{HashMap, HashSet},
    sync::Mutex,
    time::{Duration, Instant},
};

use base::message_proto::{
    message, misc, video_frame, ChatMessage, Message, Misc, OptionMessage, VideoFrame,
};
use hbb_common::{config::Config, log};
use sha2::{Digest, Sha256};

pub const AYAR: &str = "uzak-izle";
const EN_COK: usize = 3;
const SOHBET_EN_COK: usize = 500;

lazy_static::lazy_static! {
    // Bağlantı kimliği -> izleyicinin (web) ID'si. P2P'ye geçerken aynı izleyici kısa süre iki
    // bağlantıyla görünür; sınır farklı ID sayısına göre uygulanır.
    static ref IZLEYICILER: Mutex<HashMap<i32, String>> = Default::default();
    // İzleyici ID'si -> en son ne zaman bağlıydı. Kısa süre içinde geri gelen izleyici
    // paylaşanın ekranında yeniden pencere açtırmasın diye.
    static ref SON_GORULME: Mutex<HashMap<String, Instant>> = Default::default();
    // Bağlantı kimliği -> SON_GORULME anahtarı (tarayıcının kalıcı cihaz kimliği).
    static ref CIHAZLAR: Mutex<HashMap<i32, String>> = Default::default();
}

/// Yeniden bağlanma sayılacak süre.
const SESSIZ_SURE: Duration = Duration::from_secs(30 * 60);

/// Bu izleyici az önce de bağlıydıysa (ya da şu an başka bağlantıyla bağlıysa) true.
/// `cihaz`: web izleyicinin kalıcı kimliği (LoginRequest.hwid); web ID her bağlantıda yenilenir.
pub fn yeniden_mi(conn_id: i32, izleyici_id: &str, cihaz: &[u8]) -> bool {
    let anahtar = if cihaz.is_empty() {
        izleyici_id.to_owned()
    } else {
        cihaz.iter().take(32).map(|b| format!("{b:02x}")).collect()
    };
    let simdi_bagli = IZLEYICILER
        .lock()
        .unwrap()
        .iter()
        .any(|(c, i)| *c != conn_id && i == izleyici_id);
    let mut son = SON_GORULME.lock().unwrap();
    son.retain(|_, t| t.elapsed() < SESSIZ_SURE);
    let yakin = son.contains_key(&anahtar);
    son.insert(anahtar.clone(), Instant::now());
    CIHAZLAR.lock().unwrap().insert(conn_id, anahtar);
    simdi_bagli || yakin
}

/// Bu kadar bekleyen kare izleyicinin hattının tıkandığını gösterir.
const TIKANMA: Duration = Duration::from_millis(400);

/// Oturum sürdükçe tutulur; düşünce izleyici sayısından çıkar.
pub struct Izleyici {
    conn_id: i32,
    kod: String,
    atliyor: bool,
    son_yenile: Option<Instant>,
    yenile_adim: u32,
    pencere: bool,
}

impl Izleyici {
    /// Paylaşım durdurulduysa ya da yeni kod üretildiyse false.
    /// Tüm ekran / tek pencere seçimi değiştiyse de false: izleyici yeniden bağlanıp yeni kaynağa geçer.
    pub fn gecerli(&self) -> bool {
        Config::get_option(AYAR) == self.kod && super::uzak_pencere::aktif() == self.pencere
    }

    pub fn kod_gecerli(&self) -> bool {
        Config::get_option(AYAR) == self.kod
    }

    /// Tek uygulama penceresi paylaşılıyor (uzak_pencere.rs).
    pub fn pencere(&self) -> bool {
        self.pencere
    }

    /// Hattı tıkanan izleyiciye bekleyen kareler gönderilmez; akış anahtar kareden sürer.
    /// Dönüş: (kareyi atla, anahtar kare iste).
    pub fn kare_suz(&mut self, bekleme: Duration, msg: &Message) -> (bool, bool) {
        let Some(message::Union::VideoFrame(vf)) = &msg.union else {
            return (false, false);
        };
        let anahtar = anahtar_mi(vf);
        if !self.atliyor {
            if bekleme < TIKANMA || anahtar {
                return (false, false);
            }
            self.atliyor = true;
            self.son_yenile = Some(Instant::now());
            self.yenile_adim = 0;
            hbb_common::throttled_log!(
                Duration::from_secs(10),
                info,
                "uzak izle: izleyici hatti tikandi ({} ms), kareler atiliyor",
                bekleme.as_millis()
            );
            return (true, true);
        }
        if anahtar && bekleme < TIKANMA {
            self.atliyor = false;
            self.yenile_adim = 0;
            return (false, false);
        }
        // Yenileme kodlayıcıyı herkes için yeniden kurar (video_service SWITCH): hat düzelmedikçe seyrekleşir.
        let ara = Duration::from_secs(1 << self.yenile_adim.min(3));
        let yenile = self.son_yenile.map_or(true, |t| t.elapsed() >= ara);
        if yenile {
            self.son_yenile = Some(Instant::now());
            self.yenile_adim += 1;
        }
        (true, yenile)
    }
}

fn anahtar_mi(vf: &VideoFrame) -> bool {
    use video_frame::Union::*;
    match &vf.union {
        Some(Vp8s(f) | Vp9s(f) | Av1s(f) | H264s(f) | H265s(f)) => f.frames.iter().any(|e| e.key),
        _ => true,
    }
}

/// Bu bağlantı paylaşım linkiyle gelen bir izleyici mi.
pub fn izleyici_mi(conn_id: i32) -> bool {
    IZLEYICILER.lock().unwrap().contains_key(&conn_id)
}

/// Gecikmeye göre kare hızı (video_qos.rs adjust_fps): izleyiciler de bağlıysa izleyici olmayanların en
/// küçüğü; yalnız izleyiciler varsa en hızlısı (yavaşlar kare_suz ile kare atlar). İzleyici yoksa None.
pub fn qos_fps(kullanicilar: impl Iterator<Item = (i32, u32)>) -> Option<u32> {
    let izleyiciler = IZLEYICILER.lock().unwrap();
    let (mut izleyen, mut diger) = (None::<u32>, None::<u32>);
    for (id, fps) in kullanicilar {
        if izleyiciler.contains_key(&id) {
            izleyen = Some(izleyen.map_or(fps, |f| f.max(fps)));
        } else {
            diger = Some(diger.map_or(fps, |f| f.min(fps)));
        }
    }
    izleyen.map(|i| diger.unwrap_or(i))
}

/// İzleyicinin gecikmesi, izleyici olmayan bir bağlantı da varsa bit hızını düşürmez.
pub fn qos_gecikme_yok_say(id: i32, kullanicilar: impl Iterator<Item = i32>) -> bool {
    let izleyiciler = IZLEYICILER.lock().unwrap();
    izleyiciler.contains_key(&id) && kullanicilar.into_iter().any(|k| !izleyiciler.contains_key(&k))
}

/// Ekran yakalama döngüsü bir sonraki kareye geçebilir mi: izleyiciler beklenmez,
/// yavaş bir izleyici herkesin görüntüsünü dondurmasın (kare atma kare_suz'da).
pub fn kare_beklemesi_bitti(gonderilen: &HashSet<i32>, alinan: &HashSet<i32>) -> bool {
    let izleyiciler = IZLEYICILER.lock().unwrap();
    gonderilen
        .iter()
        .all(|id| alinan.contains(id) || izleyiciler.contains_key(id))
}

impl Drop for Izleyici {
    fn drop(&mut self) {
        IZLEYICILER.lock().unwrap().remove(&self.conn_id);
        if let Some(k) = CIHAZLAR.lock().unwrap().remove(&self.conn_id) {
            SON_GORULME.lock().unwrap().insert(k, Instant::now());
        }
        super::uzak_oyun::ayril(self.conn_id);
    }
}

fn ozet(kod: &str, challenge: &str) -> String {
    let mut h = Sha256::new();
    h.update(kod.as_bytes());
    h.update(challenge.as_bytes());
    hex::encode(h.finalize())
}

fn esit(a: &[u8], b: &[u8]) -> bool {
    a.len() == b.len() && a.iter().zip(b).fold(0u8, |f, (x, y)| f | (x ^ y)) == 0
}

pub fn giris(
    gelen: &str,
    challenge: &str,
    conn_id: i32,
    izleyici_id: &str,
    goruntu_oturumu: bool,
) -> Result<Izleyici, &'static str> {
    let kod = Config::get_option(AYAR);
    if kod.is_empty() {
        return Err("Ekran paylaşımı kapalı");
    }
    if !goruntu_oturumu || !esit(ozet(&kod, challenge).as_bytes(), gelen.as_bytes()) {
        return Err("Paylaşım linki geçersiz ya da süresi dolmuş");
    }
    let mut izleyiciler = IZLEYICILER.lock().unwrap();
    let kisiler: HashSet<&String> = izleyiciler.values().collect();
    if !kisiler.contains(&izleyici_id.to_owned()) && kisiler.len() >= EN_COK {
        return Err("Bu paylaşımı şu an en çok 3 kişi izleyebilir");
    }
    izleyiciler.insert(conn_id, izleyici_id.to_owned());
    log::info!("uzak izle: izleyici kabul edildi ({} bağlantı)", izleyiciler.len());
    Ok(Izleyici {
        conn_id,
        kod,
        atliyor: false,
        son_yenile: None,
        yenile_adim: 0,
        pencere: super::uzak_pencere::aktif(),
    })
}

/// İzleyicinin değiştirebileceği seçenekler: ses, kodek, imleç. Kalite verilmez, fps 60'a sabit:
/// kodlayıcı ekran başına ortak, fps tüm bağlantıların en küçüğü (video_qos.rs highest_fps);
/// izleyicinin seçimi host sahibinin kendi oturumunu da düşürürdü.
pub fn secenek_suz(o: &OptionMessage) -> OptionMessage {
    OptionMessage {
        custom_fps: 60,
        disable_audio: o.disable_audio,
        show_remote_cursor: o.show_remote_cursor,
        supported_decoding: o.supported_decoding.clone(),
        ..Default::default()
    }
}

/// İzle oturumundan gelen mesaj: izinliyse (gerekirse süzülmüş hâli) döner, değilse None.
pub fn suz(msg: Message) -> Option<Message> {
    match &msg.union {
        Some(message::Union::TestDelay(_)) => Some(msg),
        Some(message::Union::Misc(m)) => match &m.union {
            Some(misc::Union::Option(o)) => {
                let mut yeni = Misc::new();
                yeni.set_option(secenek_suz(o));
                let mut out = Message::new();
                out.set_misc(yeni);
                Some(out)
            }
            Some(misc::Union::ChatMessage(c)) => {
                let mut yeni = Misc::new();
                yeni.set_chat_message(ChatMessage {
                    text: c.text.chars().take(SOHBET_EN_COK).collect(),
                    ..Default::default()
                });
                let mut out = Message::new();
                out.set_misc(yeni);
                Some(out)
            }
            // Tek pencere paylaşılırken izleyici monitöre geçemez.
            Some(misc::Union::SwitchDisplay(_)) | Some(misc::Union::CaptureDisplays(_))
                if super::uzak_pencere::aktif() =>
            {
                None
            }
            Some(misc::Union::SwitchDisplay(_))
            | Some(misc::Union::RefreshVideo(_))
            | Some(misc::Union::VideoReceived(_))
            | Some(misc::Union::CaptureDisplays(_))
            | Some(misc::Union::RefreshVideoDisplay(_))
            | Some(misc::Union::RequestCursorData(_))
            | Some(misc::Union::UzakWebrtc(_)) => Some(msg),
            _ => None,
        },
        _ => None,
    }
}

#[cfg(test)]
mod test {
    use super::*;

    #[test]
    fn ozet_ve_suzme() {
        // Web istemcisi sha256(kod + challenge) hesaplar: "abc" ile "x" -> sha256("abcx").
        assert_eq!(ozet("abc", "x"), hex::encode(Sha256::digest(b"abcx")));
        assert!(esit(b"ab", b"ab") && !esit(b"ab", b"ac") && !esit(b"ab", b"abc"));
        let mut m = Message::new();
        let mut misc = Misc::new();
        misc.set_option(OptionMessage {
            privacy_mode: base::message_proto::option_message::BoolOption::Yes.into(),
            custom_fps: 5,
            ..Default::default()
        });
        m.set_misc(misc);
        let s = suz(m).unwrap();
        let o = s.misc().option();
        assert_eq!(o.custom_fps, 60);
        assert_eq!(o.privacy_mode.value(), 0);
        let mut m = Message::new();
        m.set_key_event(Default::default());
        assert!(suz(m).is_none());
    }

    fn kare(anahtar: bool) -> Message {
        let mut vf = VideoFrame::new();
        vf.set_h264s(base::message_proto::EncodedVideoFrames {
            frames: vec![base::message_proto::EncodedVideoFrame {
                key: anahtar,
                ..Default::default()
            }],
            ..Default::default()
        });
        let mut m = Message::new();
        m.set_video_frame(vf);
        m
    }

    #[test]
    fn yavas_izleyici_beklenmez_ve_kare_atlar() {
        IZLEYICILER.lock().unwrap().insert(-9001, "web".into());
        let gonderilen: HashSet<i32> = [-9001, -9002].into();
        assert!(!kare_beklemesi_bitti(&gonderilen, &HashSet::new()));
        assert!(kare_beklemesi_bitti(&gonderilen, &[-9002].into()));
        assert_eq!(qos_fps([(-9001, 5), (-9002, 30)].into_iter()), Some(30));
        assert_eq!(qos_fps([(-9002, 30)].into_iter()), None);

        let mut i = Izleyici { conn_id: -9001, kod: String::new(), atliyor: false, son_yenile: None, yenile_adim: 0, pencere: false };
        let az = Duration::from_millis(10);
        let cok = Duration::from_millis(900);
        assert_eq!(i.kare_suz(az, &kare(false)), (false, false));
        assert_eq!(i.kare_suz(cok, &kare(false)), (true, true));
        assert_eq!(i.kare_suz(az, &kare(false)), (true, false));
        assert_eq!(i.kare_suz(az, &kare(true)), (false, false));
        assert_eq!(i.kare_suz(az, &kare(false)), (false, false));
        drop(i);
        assert!(!izleyici_mi(-9001));
    }
}
