//! Oyun modu: Moonlight (Apollo) akışını oturumun kendi video hattına sokar.
//! Kareler display 0'ın video kuyruğuna RustDesk VideoFrame olarak girer; çözücü,
//! texture ve ölçekleme RustDesk'in mevcut yolunu kullanır. Oyun modundayken
//! eşten gelen görüntü kareleri atılır.
use crate::client::MediaData;
use base::message_proto::{video_frame, EncodedVideoFrame, EncodedVideoFrames, OyunCevap, OyunIstek, VideoFrame};
use crossbeam_queue::ArrayQueue;
use hbb_common::{config::Config, log};
use oyun::{akis, ffi, kimlik::Kimlik, nvhttp::Sunucu};
use std::{
    collections::HashMap,
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc, Mutex, RwLock,
    },
};

type Kuyruk = Arc<RwLock<ArrayQueue<VideoFrame>>>;

struct Hat {
    kuyruk: Kuyruk,
    gonderici: std::sync::mpsc::Sender<MediaData>,
}

lazy_static::lazy_static! {
    static ref HATLAR: Mutex<HashMap<String, Hat>> = Default::default();
    static ref AKTIF: Mutex<Option<(String, Arc<AtomicBool>)>> = Default::default();
}

/// io_loop: display 0 video hattı kurulunca çağrılır.
pub fn hat_kaydet(id: &str, display: usize, kuyruk: Kuyruk, gonderici: std::sync::mpsc::Sender<MediaData>) {
    if display == 0 {
        HATLAR.lock().unwrap().insert(id.to_owned(), Hat { kuyruk, gonderici });
    }
}

/// io_loop: eşten gelen kare atılsın mı?
pub fn aktif(id: &str) -> bool {
    AKTIF.lock().unwrap().as_ref().map_or(false, |(a, _)| a == id)
}

fn kimlik() -> Result<Kimlik, String> {
    Kimlik::yukle_ya_da_uret(&Config::path("oyun")).map_err(|e| e.to_string())
}

/// Bağlanılacak adres: doğrudan IP oturumunda ID'nin kendisi, yoksa eşin `oyun-adres` seçeneği.
pub fn adres(id: &str, secenek: &str) -> Option<String> {
    if !secenek.is_empty() {
        return Some(secenek.to_owned());
    }
    if crate::common::is_direct_ip_access(id) {
        let a = id.trim_start_matches('[');
        return Some(match a.rsplit_once(']') {
            Some((ip, _)) => ip.to_owned(),
            None => a.split(':').next().unwrap_or(a).to_owned(),
        });
    }
    None
}

fn sunucu_sertifikasi_yolu(adres: &str) -> std::path::PathBuf {
    Config::path("oyun").join(format!("sunucu-{}.crt", adres.replace([':', '[', ']'], "_")))
}

/// `adres` "ip" ya da "ip:taban_port" (Apollo `port` ayarı; https = taban - 5).
fn sunucu_ac<'a>(adres: &str, kimlik: &'a Kimlik) -> Sunucu<'a> {
    match adres.rsplit_once(':').filter(|(h, _)| !h.contains(':')).and_then(|(h, p)| Some((h, p.parse::<u16>().ok()?))) {
        Some((h, p)) => {
            let mut s = Sunucu::yeni(h, kimlik);
            s.http_port = p;
            s.https_port = p.saturating_sub(5);
            s
        }
        None => Sunucu::yeni(adres, kimlik),
    }
}

/// Bağlanılacak Apollo: `adres` "ip[:taban]", `anahtar` sunucu sertifikası dosyasının adı,
/// `kaydirma` VDS aktarmasında Apollo portlarına eklenen fark (doğrudan bağlantıda 0).
#[derive(Clone)]
struct Hedef {
    adres: String,
    anahtar: String,
    kaydirma: i32,
}

fn hedef_ac<'a>(h: &Hedef, kimlik: &'a Kimlik) -> Sunucu<'a> {
    let mut s = sunucu_ac(&h.adres, kimlik);
    s.port_kaydirma = h.kaydirma;
    s.sunucu_sertifikasi = sertifika_oku(&h.anahtar);
    s
}

struct Enjekte {
    id: String,
    sayac: i64,
    /// Video hattı henüz yokken kare atıldı: hat gelince anahtar kare istenir.
    hat_yoktu: bool,
}

impl akis::Dinleyici for Enjekte {
    fn video_kur(&mut self, bicim: u32, w: u32, h: u32, fps: u32) -> bool {
        log::info!("oyun modu video: 0x{bicim:x} {w}x{h}@{fps}");
        // Sunucu istenen biçimlerden birini seçer; kareler o biçimle etiketlenir.
        BICIM.store(bicim & ffi::VIDEO_FORMAT_MASK_H265 != 0, Ordering::Relaxed);
        true
    }

    fn kare(&mut self, veri: &[u8], idr: bool, _no: i32) -> bool {
        let hatlar = HATLAR.lock().unwrap();
        let Some(hat) = hatlar.get(&self.id) else {
            self.hat_yoktu = true;
            return true;
        };
        let idr_iste = std::mem::take(&mut self.hat_yoktu) && !idr;
        self.sayac += 1;
        let kare = EncodedVideoFrame { data: veri.to_vec().into(), key: idr, pts: self.sayac, ..Default::default() };
        let kareler = EncodedVideoFrames { frames: vec![kare], ..Default::default() };
        let mut vf = VideoFrame { display: 0, ..Default::default() };
        vf.union = Some(if BICIM.load(Ordering::Relaxed) {
            video_frame::Union::H265s(kareler)
        } else {
            video_frame::Union::H264s(kareler)
        });
        if idr {
            hat.gonderici.send(MediaData::VideoFrame(Box::new(vf))).ok();
            return true;
        }
        let dolu = hat.kuyruk.read().unwrap().force_push(vf).is_some();
        hat.gonderici.send(MediaData::VideoQueue).ok();
        // Kuyruk taştıysa referans zinciri koptu: yeni anahtar kare iste.
        !dolu && !idr_iste
    }

    fn asama(&mut self, a: &str, h: Option<i32>) {
        match h {
            Some(h) => log::warn!("oyun modu asama basarisiz: {a} ({h})"),
            None => log::debug!("oyun modu asama: {a}"),
        }
    }

    fn baglanti_kalitesi(&mut self, kotu: bool) {
        let mut k = KOTU_BASLANGIC.lock().unwrap();
        if kotu {
            k.get_or_insert_with(std::time::Instant::now);
        } else {
            *k = None;
        }
        log::info!("oyun modu baglanti kalitesi: {}", if kotu { "kotu" } else { "iyi" });
    }

    fn bitti(&mut self, kod: i32) {
        log::info!("oyun modu akisi bitti: {kod}");
        if let Some((_, calisiyor)) = AKTIF.lock().unwrap().as_ref() {
            calisiyor.store(false, Ordering::Relaxed);
        }
    }
}

static BICIM: AtomicBool = AtomicBool::new(false);
static KOTU_BASLANGIC: Mutex<Option<std::time::Instant>> = Mutex::new(None);
const EN_AZ_BIT_HIZI: u32 = 1000;

lazy_static::lazy_static! {
    /// Eş başına, kötü bağlantı yüzünden inilen bit hızı (kbps). Uygulama açık kaldıkça geçerli.
    static ref OGRENILEN_BIT_HIZI: Mutex<HashMap<String, u32>> = Default::default();
}

/// Moonlight akış sırasında bit hızını uyarlamaz: bağlantı 3 sn kötü kalırsa bit hızı yarıya iner
/// ve akış yeniden kurulur. Yavaş hatta (ör. VDS aktarması, düşük yükleme hızı) sabit 20 Mbit
/// kayıpla 1 fps'e düşer.
fn bit_hizi_dusur(id: &str, ayar: &mut akis::AkisAyari) -> bool {
    let mut k = KOTU_BASLANGIC.lock().unwrap();
    let Some(t) = *k else {
        return false;
    };
    if t.elapsed() < std::time::Duration::from_secs(3) || ayar.bit_hizi_kbps <= EN_AZ_BIT_HIZI {
        return false;
    }
    *k = None;
    let yeni = (ayar.bit_hizi_kbps / 2).max(EN_AZ_BIT_HIZI);
    log::info!("oyun modu: baglanti kotu, bit hizi {} -> {yeni} kbps", ayar.bit_hizi_kbps);
    ayar.bit_hizi_kbps = yeni;
    OGRENILEN_BIT_HIZI.lock().unwrap().insert(id.to_owned(), yeni);
    true
}

fn yeniden_baslat(id: &str, hedef: &Hedef, ayar: &akis::AkisAyari) -> Result<akis::Akis, String> {
    let kimlik = kimlik()?;
    let s = hedef_ac(hedef, &kimlik);
    let bilgi = s.bilgi().map_err(|e| e.to_string())?;
    akis::Akis::baslat(&s, &bilgi, ayar, Box::new(Enjekte { id: id.to_owned(), sayac: 0, hat_yoktu: false }))
        .map_err(|e| e.to_string())
}

/// Oyun modunu başlatır. Akış ayrı bir iş parçacığında sürer; hata metni döner.
fn baslat(id: &str, hedef: Hedef, genislik: u32, yukseklik: u32, fps: u32) -> Result<(), String> {
    if AKTIF.lock().unwrap().is_some() {
        return Err("oyun modu zaten acik".into());
    }
    let kimlik = kimlik()?;
    let s = hedef_ac(&hedef, &kimlik);
    let aktarma = hedef.kaydirma != 0;
    let bilgi = s.bilgi().map_err(|e| e.to_string())?;
    if !bilgi.eslesmis {
        return Err("oyun sunucusu ile eslesme yok".into());
    }
    let uygulama = s
        .uygulamalar()
        .map_err(|e| e.to_string())?
        .into_iter()
        .next()
        .ok_or("sunucuda uygulama yok")?;
    let hevc = h265_cozulebilir();
    let ayar = akis::AkisAyari {
        uygulama_id: uygulama.id,
        genislik,
        yukseklik,
        fps,
        bit_hizi_kbps: {
            let b = mod_bit_hizi(genislik, yukseklik, fps);
            OGRENILEN_BIT_HIZI.lock().unwrap().get(id).map_or(b, |o| b.min(*o))
        },
        // VDS aktarmasında küçük paket (yol MTU'su bilinmiyor).
        uzak_ag: aktarma,
        // HEVC çözülebiliyorsa ikisi de istenir; sunucu destekliyorsa HEVC'yi seçer.
        video_bicimleri: if hevc { ffi::VIDEO_FORMAT_H264 | ffi::VIDEO_FORMAT_H265 } else { ffi::VIDEO_FORMAT_H264 },
        // Ses şimdilik RustDesk kanalından gelir; Apollo sesi host'ta çalsın ki yakalanabilsin.
        ses_yerelde_cal: true,
    };
    let calisiyor = Arc::new(AtomicBool::new(true));
    *AKTIF.lock().unwrap() = Some((id.to_owned(), calisiyor.clone()));
    *KOTU_BASLANGIC.lock().unwrap() = None;
    let akis = match akis::Akis::baslat(&s, &bilgi, &ayar, Box::new(Enjekte { id: id.to_owned(), sayac: 0, hat_yoktu: false })) {
        Ok(a) => a,
        Err(e) => {
            *AKTIF.lock().unwrap() = None;
            return Err(e.to_string());
        }
    };
    let id = id.to_owned();
    let mut ayar = ayar;
    std::thread::spawn(move || {
        let mut akis = Some(akis);
        while calisiyor.load(Ordering::Relaxed) {
            std::thread::sleep(std::time::Duration::from_millis(200));
            if bit_hizi_dusur(&id, &mut ayar) {
                drop(akis.take());
                match yeniden_baslat(&id, &hedef, &ayar) {
                    Ok(a) => akis = Some(a),
                    Err(e) => {
                        log::warn!("oyun modu yeniden baslatilamadi: {e}");
                        break;
                    }
                }
            }
        }
        drop(akis);
        if let Ok(k) = kimlik_ve_kapat(&hedef) {
            log::info!("oyun modu kapandi: {k}");
        }
        *AKTIF.lock().unwrap() = None;
    });
    Ok(())
}

fn kimlik_ve_kapat(hedef: &Hedef) -> Result<String, String> {
    let kimlik = kimlik()?;
    hedef_ac(hedef, &kimlik).kapat().map_err(|e| e.to_string())?;
    Ok(hedef.adres.clone())
}

pub fn durdur() {
    if let Some((_, calisiyor)) = AKTIF.lock().unwrap().as_ref() {
        calisiyor.store(false, Ordering::Relaxed);
    }
}

lazy_static::lazy_static! {
    static ref BEKLEYEN: Mutex<HashMap<String, std::sync::mpsc::Sender<OyunCevap>>> = Default::default();
}

/// io_loop: host'tan eşleştirme cevabı geldi.
pub fn cevap(id: &str, c: OyunCevap) {
    if let Some(tx) = BEKLEYEN.lock().unwrap().get(id) {
        tx.send(c).ok();
    }
}

fn sertifika_oku(adres: &str) -> Option<oyun::openssl::x509::X509> {
    oyun::openssl::x509::X509::from_pem(&std::fs::read(sunucu_sertifikasi_yolu(adres)).ok()?).ok()
}

/// Adresi ve eşleşmeyi RustDesk kanalı üzerinden host'tan alıp oyun modunu açar.
/// Kullanıcı PIN ya da adres görmez. Arka planda çalışır; hata `hata_bildir` ile döner.
pub fn otomatik_baslat(
    id: String,
    sabit_adres: Option<String>,
    gonder: Box<dyn Fn(OyunIstek) + Send>,
    hata_bildir: Box<dyn Fn(String) + Send>,
) {
    let (tx, rx) = std::sync::mpsc::channel();
    {
        let mut b = BEKLEYEN.lock().unwrap();
        if b.contains_key(&id) {
            return;
        }
        b.insert(id.clone(), tx);
    }
    std::thread::spawn(move || {
        let sonuc = otomatik(&id, sabit_adres, &*gonder, &rx);
        BEKLEYEN.lock().unwrap().remove(&id);
        if let Err(e) = sonuc {
            log::warn!("oyun modu acilamadi: {e}");
            hata_bildir(e);
        }
    });
}

fn otomatik(
    id: &str,
    sabit_adres: Option<String>,
    gonder: &dyn Fn(OyunIstek),
    rx: &std::sync::mpsc::Receiver<OyunCevap>,
) -> Result<(), String> {
    use std::time::Duration;
    let kimlik = kimlik()?;
    let mut host_ekran = EKRAN.lock().unwrap().get(id).copied().unwrap_or((0, 0, 0));
    let hedef = match sabit_adres {
        Some(a) => Hedef { anahtar: a.clone(), adres: a, kaydirma: 0 },
        None => {
            gonder(OyunIstek::default());
            let c = rx.recv_timeout(Duration::from_secs(15)).map_err(|_| "uzak cihaz yanit vermedi")?;
            if !c.hata.is_empty() {
                return Err(c.hata);
            }
            if c.ekran_genislik > 0 && c.ekran_yukseklik > 0 {
                host_ekran = (c.ekran_genislik, c.ekran_yukseklik, c.ekran_hz);
            }
            hedef_sec(id, &c, &kimlik)?
        }
    };
    let bilgi = hedef_ac(&hedef, &kimlik).bilgi().map_err(|e| e.to_string())?;
    if !bilgi.eslesmis {
        let pin = format!("{:04}", hbb_common::rand::random::<u16>() % 10000);
        while rx.try_recv().is_ok() {}
        gonder(OyunIstek { pin: pin.clone(), ..Default::default() });
        let mut s = hedef_ac(&hedef, &kimlik);
        s.sunucu_sertifikasi = None;
        if let Err(e) = s.eslestir(&pin, bilgi.ana_surum()) {
            let host = rx.recv_timeout(Duration::from_secs(1)).ok().map(|c| c.hata).filter(|h| !h.is_empty());
            return Err(host.unwrap_or_else(|| e.to_string()));
        }
        let pem = s.sunucu_sertifikasi.as_ref().ok_or("sunucu sertifikasi yok")?.to_pem().map_err(|e| e.to_string())?;
        std::fs::create_dir_all(Config::path("oyun")).ok();
        std::fs::write(sunucu_sertifikasi_yolu(&hedef.anahtar), pem).map_err(|e| e.to_string())?;
        log::info!("oyun sunucusu ile eslesildi: {}", hedef.adres);
    }
    let (w, h, fps) = mod_sinirla(akis_boyutu(host_ekran, istemci_ekrani()));
    log::info!("oyun modu ({}): host ekrani {host_ekran:?}, akis {w}x{h}@{fps}", goruntu_modu());
    // Mod değişiminde eski akışın kapanmasını bekle.
    for _ in 0..30 {
        if AKTIF.lock().unwrap().is_none() {
            break;
        }
        std::thread::sleep(Duration::from_millis(100));
    }
    baslat(id, hedef, w, h, fps)
}

lazy_static::lazy_static! {
    static ref EKRAN: Mutex<HashMap<String, (u32, u32, u32)>> = Default::default();
}

/// io_loop: PeerInfo'daki ekran boyutu (host yenileme hızını bildirmezse yedek).
pub fn ekran_ipucu(id: &str, genislik: i32, yukseklik: i32) {
    if genislik > 0 && yukseklik > 0 {
        EKRAN.lock().unwrap().insert(id.to_owned(), (genislik as u32, yukseklik as u32, 0));
    }
}

/// Windows: birincil ekranın gerçek modu (piksel, Hz). Host da bunu OyunCevap'ta yollar.
#[cfg(windows)]
pub fn birincil_ekran() -> Option<(u32, u32, u32)> {
    use winapi::um::{wingdi::DEVMODEW, winuser::{EnumDisplaySettingsW, ENUM_CURRENT_SETTINGS}};
    let mut dm: DEVMODEW = unsafe { std::mem::zeroed() };
    dm.dmSize = std::mem::size_of::<DEVMODEW>() as u16;
    if unsafe { EnumDisplaySettingsW(std::ptr::null(), ENUM_CURRENT_SETTINGS, &mut dm) } == 0 {
        return None;
    }
    Some((dm.dmPelsWidth, dm.dmPelsHeight, dm.dmDisplayFrequency))
}

fn istemci_ekrani() -> Option<(u32, u32, u32)> {
    #[cfg(windows)]
    return birincil_ekran();
    #[cfg(not(windows))]
    None
}

fn hz_yuvarla(hz: u32) -> u32 {
    match hz {
        0 | 1 => 60,
        58..=61 => 60,
        118..=121 => 120,
        x => x,
    }
}

/// Akış boyutu: host ekranı, istemci ekranına sığacak kadar küçültülür (en-boy korunur);
/// en fazla 3840x2160@120.
fn akis_boyutu(host: (u32, u32, u32), istemci: Option<(u32, u32, u32)>) -> (u32, u32, u32) {
    let (mut w, mut h, hz) = if host.0 > 0 && host.1 > 0 { host } else { (1920, 1080, 60) };
    let mut fps = hz_yuvarla(hz);
    let (sw, sh) = match istemci {
        Some((cw, ch, chz)) if cw > 0 && ch > 0 => {
            if chz > 1 {
                fps = fps.min(hz_yuvarla(chz));
            }
            (cw.min(3840), ch.min(2160))
        }
        _ => (3840, 2160),
    };
    if w > sw || h > sh {
        let f = (sw as f64 / w as f64).min(sh as f64 / h as f64);
        w = (w as f64 * f) as u32;
        h = (h as f64 * f) as u32;
    }
    (w & !1, h & !1, fps.clamp(30, 120))
}

/// Moonlight-qt'ye benzer: 1080p60 için 20 Mbit/s, piksel hızıyla alt doğrusal artar
/// (1440p60 ~32, 4K60 ~60, 4K120 ~100). Moonlight/Sunshine akış sırasında bit hızını uyarlamaz.
fn bit_hizi(w: u32, h: u32, fps: u32) -> u32 {
    let oran = (w as f64 * h as f64 * fps as f64) / (1920.0 * 1080.0 * 60.0);
    ((20000.0 * oran.powf(0.8)) as u32).clamp(5000, 100000)
}

/// Kullanıcının seçtiği görüntü modu (yerel ayar "uzak-goruntu").
/// akici: 1080p60 (varsayılan), hz: 1080p120, kalite: 1440p60, film: 1440p30 yüksek bit hızı, tam: ekran kadar (4K120'ye dek).
pub fn goruntu_modu() -> String {
    let m = hbb_common::config::LocalConfig::get_option("uzak-goruntu");
    match m.as_str() {
        "hz" | "kalite" | "film" | "tam" => m,
        _ => "akici".to_owned(),
    }
}

fn mod_sinirla((w, h, fps): (u32, u32, u32)) -> (u32, u32, u32) {
    let (sw, sh, sfps) = match goruntu_modu().as_str() {
        "hz" => (1920, 1080, 120),
        "kalite" => (2560, 1440, 60),
        "film" => (2560, 1440, 30),
        "tam" => (3840, 2160, 120),
        _ => (1920, 1080, 60),
    };
    let (mut w, mut h) = (w, h);
    if w > sw || h > sh {
        let f = (sw as f64 / w as f64).min(sh as f64 / h as f64);
        w = (w as f64 * f) as u32;
        h = (h as f64 * f) as u32;
    }
    (w & !1, h & !1, fps.min(sfps))
}

fn mod_bit_hizi(w: u32, h: u32, fps: u32) -> u32 {
    match goruntu_modu().as_str() {
        // Film: kare başına bol bit (60 fps'lik bütçe 30 fps'e) -> net görüntü.
        "film" => bit_hizi(w, h, 60),
        "kalite" => (bit_hizi(w, h, fps) as f64 * 1.3) as u32,
        _ => bit_hizi(w, h, fps),
    }
}

fn h265_cozulebilir() -> bool {
    let d = scrap::codec::Decoder::supported_decodings(None, true, None, &vec![]);
    d.ability_h265 > 0
}

/// Önce host'un LAN/genel adreslerini paralel dener (Apollo uniqueid doğrulanır);
/// hiçbiri olmazsa host'un açtığı VDS aktarma oturumunu sahiplenir.
fn hedef_sec(id: &str, c: &OyunCevap, kimlik: &Kimlik) -> Result<Hedef, String> {
    let port = if c.port == 0 { 47989 } else { c.port as u16 };
    let anahtar = |yedek: String| if c.benzersiz.is_empty() { yedek } else { format!("u-{}", c.benzersiz) };
    let adresler: Vec<String> =
        c.adresler.iter().map(|a| if port == 47989 { a.clone() } else { format!("{a}:{port}") }).collect();
    if let Some(a) = dogrudan_bul(&adresler, &c.benzersiz, kimlik) {
        log::info!("oyun modu dogrudan: {a}");
        return Ok(Hedef { anahtar: anahtar(a.clone()), adres: a, kaydirma: 0 });
    }
    if c.tunel {
        match super::oyun_tunel::kur(id) {
            // Apollo tünelden gerçekten cevap vermeli; yoksa VDS'e düşülür.
            Ok(b) if dogrudan_bul(&[format!("127.0.0.1:{b}")], &c.benzersiz, kimlik).is_some() => {
                log::info!("oyun modu P2P tuneli ile: yerel taban {b}");
                return Ok(Hedef {
                    anahtar: anahtar(format!("tunel-{b}")),
                    adres: format!("127.0.0.1:{b}"),
                    kaydirma: b as i32 - port as i32,
                });
            }
            Ok(_) => {
                super::oyun_tunel::kapat();
                log::info!("oyun tuneli acildi ama Apollo cevap vermedi, VDS denenecek");
            }
            Err(e) => log::info!("oyun tuneli kurulamadi, VDS denenecek: {e}"),
        }
    }
    if c.aktarma_oturum.is_empty() {
        return Err("oyun sunucusuna ulasilamadi (ayni agda misiniz?)".into());
    }
    let taban = oyun::aktarma::talep(&c.aktarma_adres, &c.aktarma_oturum, &c.aktarma_anahtar)
        .map_err(|e| format!("oyun aktarmasi: {e}"))?;
    log::info!("oyun modu VDS aktarmasi ile: {} taban {taban}", c.aktarma_adres);
    Ok(Hedef {
        anahtar: anahtar(format!("aktarma-{}", c.aktarma_oturum)),
        adres: format!("{}:{taban}", c.aktarma_adres),
        kaydirma: taban as i32 - port as i32,
    })
}

fn dogrudan_bul(adresler: &[String], benzersiz: &str, kimlik: &Kimlik) -> Option<String> {
    use std::{
        net::{TcpStream, ToSocketAddrs},
        time::{Duration, Instant},
    };
    let (tx, rx) = std::sync::mpsc::channel();
    for (i, a) in adresler.iter().enumerate() {
        let s = sunucu_ac(a, kimlik);
        let Some(sa) = (s.adres.as_str(), s.http_port).to_socket_addrs().ok().and_then(|mut x| x.next()) else {
            continue;
        };
        let tx = tx.clone();
        std::thread::spawn(move || {
            if TcpStream::connect_timeout(&sa, Duration::from_millis(1500)).is_ok() {
                tx.send(i).ok();
            }
        });
    }
    drop(tx);
    let bitis = Instant::now() + Duration::from_millis(2000);
    while let Ok(i) = rx.recv_timeout(bitis.saturating_duration_since(Instant::now())) {
        let s = sunucu_ac(&adresler[i], kimlik);
        match s.bilgi() {
            Ok(b) if benzersiz.is_empty() || b.benzersiz.eq_ignore_ascii_case(benzersiz) => return Some(adresler[i].clone()),
            Ok(b) => log::info!("oyun modu: {} baska bir sunucu ({})", adresler[i], b.benzersiz),
            Err(e) => log::debug!("oyun modu: {} bilgi alinamadi: {e}", adresler[i]),
        }
    }
    None
}

/// RustDesk çözücüsü kare çözemedi: oyun modundaysak eşten değil Apollo'dan anahtar kare iste.
pub fn cozme_hatasi(id: &str) -> bool {
    if !aktif(id) {
        return false;
    }
    unsafe { ffi::LiRequestIdrFrame() };
    true
}

/// io_loop: uzak masaüstü oturumu açıldı (PeerInfo geldi). Windows host'ta oyun modu kendiliğinden
/// açılır; kurulamazsa (Apollo yok, eski sürüm, ağ) sessizce normal modda kalınır.
pub fn kendiliginden_ac<T: crate::ui_session_interface::InvokeUiSession>(
    s: crate::ui_session_interface::Session<T>,
    platform: &str,
    ekran: Option<(i32, i32)>,
) {
    use crate::client::{Data, Interface};
    use base::message_proto::{Message, Misc};
    if platform != "Windows" {
        return;
    }
    let id = s.get_id();
    if let Some((w, h)) = ekran {
        ekran_ipucu(&id, w, h);
    }
    let sabit = adres(&id, &s.get_option("oyun-adres".to_owned()));
    {
        let s = s.clone();
        super::oyun_tunel::yol_kaydet(
            &id,
            Arc::new(move |t| {
                let mut misc = Misc::new();
                misc.set_oyun_tunel(t);
                let mut msg = Message::new();
                msg.set_misc(misc);
                s.send(Data::Message(msg));
            }),
        );
    }
    // Mobilde kendiliğinden açılmaz (hücresel veri, pil); menüden session_oyun_modu ile açılır.
    // Tünel yolu ve ekran ipucu yine de kaydedilir.
    #[cfg(any(target_os = "android", target_os = "ios"))]
    let _ = (s, sabit);
    #[cfg(not(any(target_os = "android", target_os = "ios")))]
    otomatik_baslat(
        id,
        sabit,
        Box::new(move |istek| {
            let mut misc = Misc::new();
            misc.set_oyun_istek(istek);
            let mut msg = Message::new();
            msg.set_misc(misc);
            s.send(Data::Message(msg));
        }),
        Box::new(|hata| log::info!("oyun modu acilmadi, normal modda devam: {hata}")),
    );
}

pub fn oturum_kapandi(id: &str) {
    super::oyun_tunel::oturum_kapandi(id);
    BEKLEYEN.lock().unwrap().remove(id);
    HATLAR.lock().unwrap().remove(id);
    if aktif(id) {
        durdur();
    }
}
