//! Akış oturumu: nvhttp ile uygulamayı başlatır, moonlight-common-c ile RTSP/RTP akışını alır.
//! moonlight-common-c aynı anda tek bağlantı destekler; geri çağrılar global dinleyiciye gider.
use crate::{
    ffi,
    nvhttp::{Baslatma, Sunucu, SunucuBilgisi},
    Hata, Sonuc,
};
use std::{
    ffi::{c_char, c_int, c_void, CString},
    sync::Mutex,
};

pub const fn ses_yapilandirmasi(kanal: u32, maske: u32) -> u32 {
    (maske << 16) | (kanal << 8) | 0xCA
}
pub const SES_STEREO: u32 = ses_yapilandirmasi(2, 0x3);

/// Uygulamanın (Flutter tarafı / test aracı) akış olaylarını aldığı arayüz.
pub trait Dinleyici: Send {
    /// Çözücü hazırlığı. `bicim` = ffi::VIDEO_FORMAT_*. false dönerse bağlantı kurulmaz.
    fn video_kur(&mut self, bicim: u32, genislik: u32, yukseklik: u32, fps: u32) -> bool;
    /// Tam bir kare (Annex-B, VPS/SPS/PPS dahil). `idr` anahtar kare. Dönüş: true = tamam, false = IDR iste.
    fn kare(&mut self, veri: &[u8], idr: bool, kare_no: i32) -> bool;
    fn ses_kur(&mut self, _ornek_hizi: u32, _kanal: u32, _akis: u32, _ciftli: u32, _kare_ornek: u32, _esleme: &[u8]) -> bool {
        true
    }
    /// Opus paketi.
    fn ses(&mut self, _veri: &[u8]) {}
    fn asama(&mut self, _asama: &str, _hata: Option<i32>) {}
    fn baglandi(&mut self) {}
    fn baglanti_kalitesi(&mut self, _kotu: bool) {}
    fn titresim(&mut self, _kumanda: u16, _dusuk: u16, _yuksek: u16) {}
    fn bitti(&mut self, _hata_kodu: i32) {}
}

static DINLEYICI: Mutex<Option<Box<dyn Dinleyici>>> = Mutex::new(None);
static KARE_TAMPON: Mutex<Vec<u8>> = Mutex::new(Vec::new());

fn ile<R>(f: impl FnOnce(&mut dyn Dinleyici) -> R) -> Option<R> {
    DINLEYICI.lock().ok()?.as_mut().map(|d| f(d.as_mut()))
}

unsafe fn c_str(p: *const c_char) -> String {
    if p.is_null() {
        return String::new();
    }
    std::ffi::CStr::from_ptr(p).to_string_lossy().into_owned()
}

unsafe extern "C" fn dr_setup(bicim: c_int, w: c_int, h: c_int, fps: c_int, _ctx: *mut c_void, _f: c_int) -> c_int {
    if ile(|d| d.video_kur(bicim as u32, w as u32, h as u32, fps as u32)).unwrap_or(false) {
        0
    } else {
        -1
    }
}

unsafe extern "C" fn dr_submit(du: ffi::PDECODE_UNIT) -> c_int {
    let du = &*du;
    let mut tampon = KARE_TAMPON.lock().unwrap();
    tampon.clear();
    tampon.reserve(du.fullLength.max(0) as usize);
    let mut e = du.bufferList;
    while !e.is_null() {
        let p = &*e;
        tampon.extend_from_slice(std::slice::from_raw_parts(p.data as *const u8, p.length as usize));
        e = p.next;
    }
    let idr = du.frameType == ffi::FRAME_TYPE_IDR as c_int;
    if ile(|d| d.kare(&tampon, idr, du.frameNumber)).unwrap_or(true) {
        ffi::DR_OK as c_int
    } else {
        ffi::DR_NEED_IDR
    }
}

unsafe extern "C" fn ar_init(_cfg: c_int, op: ffi::POPUS_MULTISTREAM_CONFIGURATION, _ctx: *mut c_void, _f: c_int) -> c_int {
    let o = &*op;
    let esleme = &o.mapping[..(o.channelCount as usize).min(o.mapping.len())];
    if ile(|d| {
        d.ses_kur(
            o.sampleRate as u32,
            o.channelCount as u32,
            o.streams as u32,
            o.coupledStreams as u32,
            o.samplesPerFrame as u32,
            esleme,
        )
    })
    .unwrap_or(false)
    {
        0
    } else {
        -1
    }
}

unsafe extern "C" fn ar_sample(veri: *mut c_char, boy: c_int) {
    let v = std::slice::from_raw_parts(veri as *const u8, boy.max(0) as usize);
    ile(|d| d.ses(v));
}

unsafe extern "C" fn cl_stage_start(a: c_int) {
    let ad = c_str(ffi::LiGetStageName(a));
    ile(|d| d.asama(&ad, None));
}
unsafe extern "C" fn cl_stage_failed(a: c_int, hata: c_int) {
    let ad = c_str(ffi::LiGetStageName(a));
    ile(|d| d.asama(&ad, Some(hata)));
}
unsafe extern "C" fn cl_started() {
    ile(|d| d.baglandi());
}
unsafe extern "C" fn cl_terminated(kod: c_int) {
    ile(|d| d.bitti(kod));
}
unsafe extern "C" fn cl_status(durum: c_int) {
    ile(|d| d.baglanti_kalitesi(durum != 0));
}
unsafe extern "C" fn cl_rumble(k: u16, l: u16, h: u16) {
    ile(|d| d.titresim(k, l, h));
}

pub struct AkisAyari {
    pub uygulama_id: u32,
    pub genislik: u32,
    pub yukseklik: u32,
    pub fps: u32,
    pub bit_hizi_kbps: u32,
    pub uzak_ag: bool,
    /// ffi::VIDEO_FORMAT_* birleşimi; çözücünün destekledikleri.
    pub video_bicimleri: u32,
    pub ses_yerelde_cal: bool,
}

/// Apollo'nun verdiği `rtsp://<yerel>:<port>` adresini aktarma sunucusundaki karşılığına çevirir.
fn rtsp_kaydir(url: &str, adres: &str, kaydirma: i32) -> String {
    let (sema, kalan) = url.split_once("://").unwrap_or(("rtsp", url));
    let port: i32 = kalan.trim_end_matches('/').rsplit_once(':').and_then(|(_, p)| p.parse().ok()).unwrap_or(48010);
    let host = if adres.contains(':') { format!("[{adres}]") } else { adres.to_owned() };
    format!("{sema}://{host}:{}", port + kaydirma)
}

/// Çalışan akış. Düşürülünce bağlantı kapanır (sunucudaki uygulama açık kalır, `Sunucu::kapat` ile kapanır).
pub struct Akis {
    _adres: CString,
}

impl Akis {
    pub fn baslat(sunucu: &Sunucu, bilgi: &SunucuBilgisi, ayar: &AkisAyari, dinleyici: Box<dyn Dinleyici>) -> Sonuc<Akis> {
        let mut ri_anahtar = [0u8; 16];
        openssl::rand::rand_bytes(&mut ri_anahtar)?;
        let mut idb = [0u8; 4];
        openssl::rand::rand_bytes(&mut idb)?;
        let ri_id = i32::from_be_bytes(idb);
        let ek = unsafe { c_str(ffi::LiGetLaunchUrlQueryParameters()) };
        let ses = SES_STEREO;
        let oturum = sunucu.baslat(
            &Baslatma {
                uygulama_id: ayar.uygulama_id,
                genislik: ayar.genislik,
                yukseklik: ayar.yukseklik,
                fps: ayar.fps,
                ri_anahtar,
                ri_anahtar_id: ri_id,
                ses_yerelde_cal: ayar.ses_yerelde_cal,
                surround_bilgisi: ((ses >> 16) << 16) | ((ses >> 8) & 0xFF),
                ek_parametreler: ek,
            },
            bilgi.aktif_oyun != 0 && bilgi.aktif_oyun == ayar.uygulama_id,
        )?;

        let mut sc = ffi::STREAM_CONFIGURATION::default();
        unsafe { ffi::LiInitializeStreamConfiguration(&mut sc) };
        sc.width = ayar.genislik as c_int;
        sc.height = ayar.yukseklik as c_int;
        sc.fps = ayar.fps as c_int;
        sc.bitrate = ayar.bit_hizi_kbps as c_int;
        sc.packetSize = if ayar.uzak_ag { 1024 } else { 1392 };
        sc.streamingRemotely = if ayar.uzak_ag { ffi::STREAM_CFG_REMOTE } else { ffi::STREAM_CFG_AUTO } as c_int;
        sc.audioConfiguration = ses as c_int;
        sc.supportedVideoFormats = ayar.video_bicimleri as c_int;
        sc.clientRefreshRateX100 = (ayar.fps * 100) as c_int;
        sc.colorSpace = ffi::COLORSPACE_REC_709 as c_int;
        sc.colorRange = ffi::COLOR_RANGE_LIMITED as c_int;
        sc.encryptionFlags = ffi::ENCFLG_ALL as c_int;
        for i in 0..16 {
            sc.remoteInputAesKey[i] = ri_anahtar[i] as c_char;
        }
        for (i, b) in idb.iter().enumerate() {
            sc.remoteInputAesIv[i] = *b as c_char;
        }

        let adres = CString::new(sunucu.adres.clone()).unwrap();
        let uyg = CString::new(bilgi.uygulama_surumu.clone()).unwrap();
        let gfe = CString::new(bilgi.gfe_surumu.clone()).unwrap();
        let rtsp_url = if sunucu.port_kaydirma != 0 {
            rtsp_kaydir(&oturum.rtsp_url, &sunucu.adres, sunucu.port_kaydirma)
        } else {
            oturum.rtsp_url
        };
        unsafe { ffi::LiUzakPortKaydirma(sunucu.port_kaydirma) };
        let rtsp = CString::new(rtsp_url).unwrap();
        let mut si = ffi::SERVER_INFORMATION::default();
        unsafe { ffi::LiInitializeServerInformation(&mut si) };
        si.address = adres.as_ptr();
        si.serverInfoAppVersion = uyg.as_ptr();
        si.serverInfoGfeVersion = gfe.as_ptr();
        si.rtspSessionUrl = if rtsp.as_bytes().is_empty() { std::ptr::null() } else { rtsp.as_ptr() };
        si.serverCodecModeSupport = bilgi.codec_destegi as c_int;

        let mut cl = ffi::CONNECTION_LISTENER_CALLBACKS::default();
        let mut dr = ffi::DECODER_RENDERER_CALLBACKS::default();
        let mut ar = ffi::AUDIO_RENDERER_CALLBACKS::default();
        unsafe {
            ffi::LiInitializeConnectionCallbacks(&mut cl);
            ffi::LiInitializeVideoCallbacks(&mut dr);
            ffi::LiInitializeAudioCallbacks(&mut ar);
        }
        cl.stageStarting = Some(cl_stage_start);
        cl.stageFailed = Some(cl_stage_failed);
        cl.connectionStarted = Some(cl_started);
        cl.connectionTerminated = Some(cl_terminated);
        cl.connectionStatusUpdate = Some(cl_status);
        cl.rumble = Some(cl_rumble);
        dr.setup = Some(dr_setup);
        dr.submitDecodeUnit = Some(dr_submit);
        // Kayıpta tam IDR yerine referans kare geçersizleştirme (Sunshine/Apollo destekler; Moonlight-qt
        // de HEVC/AV1 için açar). H.264'te bazı çözücüler bozuk görüntü verdiği için kapalı.
        dr.capabilities = (ffi::CAPABILITY_DIRECT_SUBMIT
            | ffi::CAPABILITY_REFERENCE_FRAME_INVALIDATION_HEVC
            | ffi::CAPABILITY_REFERENCE_FRAME_INVALIDATION_AV1) as c_int;
        ar.init = Some(ar_init);
        ar.decodeAndPlaySample = Some(ar_sample);
        ar.capabilities = ffi::CAPABILITY_DIRECT_SUBMIT as c_int;

        *DINLEYICI.lock().unwrap() = Some(dinleyici);
        let r = unsafe {
            ffi::LiStartConnection(
                &mut si,
                &mut sc,
                &mut cl,
                &mut dr,
                &mut ar,
                std::ptr::null_mut(),
                0,
                std::ptr::null_mut(),
                0,
            )
        };
        if r != 0 {
            *DINLEYICI.lock().unwrap() = None;
            return Err(Hata::Akis(format!("baglanti kurulamadi ({r})")));
        }
        Ok(Akis { _adres: adres })
    }

    pub fn idr_iste(&self) {
        unsafe { ffi::LiRequestIdrFrame() }
    }
}

impl Drop for Akis {
    fn drop(&mut self) {
        unsafe { ffi::LiStopConnection() };
        *DINLEYICI.lock().unwrap() = None;
    }
}
