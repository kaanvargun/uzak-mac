//! Uzak hesap bağlantısı: kendi hesabındaki cihaza şifresiz bağlanma.
//!
//! İstemci: giriş yapılmışsa API'den (hedef, kaynak, host challenge'ı) için imzalı bilet ister ve
//! LoginRequest.uzak_bilet içinde gönderir. Host: bileti `libs/uzak_bilet` ile doğrular; imza, hesap,
//! hedef ID, kaynak ID, challenge ve süre tutarsa şifre sormadan kabul eder. Tutmazsa normal akış.
use hbb_common::{
    config::{Config, LocalConfig},
    log, serde_json,
};

/// Host'ta giriş yapılmış hesap adı. Flutter giriş/çıkışta `mainSetOption` ile yazar (IPC ile
/// servis sürecinin Config'ine de gider; LocalConfig servis sürecinde görünmez).
pub const OPTION_HESAP: &str = "uzak-hesap";

fn simdi() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

/// İstemci tarafı: bağlanılan cihaz için kimlik bileti al (API her hedef için verir; host kendi
/// hesabı ya da güvenilen hesapsa onaysız kabul eder). Hesap yoksa, hedef başkasınınsa ya da API
/// ulaşılamazsa None (normal şifre/onay akışı).
pub async fn bilet_al(hedef: &str, challenge: &str) -> Option<String> {
    let token = erisim_jetonu();
    if token.is_empty() || challenge.is_empty() || hedef.is_empty() {
        return None;
    }
    let kaynak = Config::get_id();
    let url = format!("{}/api/uzak/bilet", crate::ui_interface::get_api_server());
    let govde = serde_json::json!({ "kaynak": kaynak, "hedef": hedef, "challenge": challenge })
        .to_string();
    let baslik = format!("Authorization: Bearer {}", token);
    let sonuc = hbb_common::tokio::time::timeout(
        std::time::Duration::from_secs(6),
        crate::post_request_with_status(url, govde, &baslik),
    )
    .await;
    match sonuc {
        Ok(Ok((200, metin))) => {
            let v: serde_json::Value = serde_json::from_str(&metin).ok()?;
            let bilet = v.get("bilet")?.as_str()?.to_owned();
            log::info!("Uzak bileti alındı, hedef {}", hedef);
            Some(bilet)
        }
        Ok(Ok((kod, _))) => {
            log::info!("Uzak bileti yok (HTTP {}), hedef {}", kod, hedef);
            None
        }
        Ok(Err(e)) => {
            log::warn!("Uzak bileti alınamadı: {}", e);
            None
        }
        Err(_) => {
            log::warn!("Uzak bileti zaman aşımı");
            None
        }
    }
}

/// Host'ta kalıcı güvenilen hesaplar (virgülle ayrılmış, küçük harf). Bir kez "Kabul" edilen
/// hesap buraya eklenir; sonraki bağlantıları onaysız geçer. Ayarlardan kaldırılabilir.
pub const OPTION_GUVENILEN: &str = "uzak-guvenilen";

/// Gelen bağlantının doğrulanmış kimliği.
pub enum Kimlik {
    /// Bilet yok ya da doğrulanamadı: her seferinde onay sorulur, kalıcı güven yok.
    Yok,
    /// Host ile aynı hesap: onaysız.
    KendiHesabi,
    /// Daha önce kabul edilmiş hesap: onaysız.
    Guvenilen(String),
    /// Doğrulanmış ama güvenilmeyen hesap: onay sorulur, kabulde güvenilenlere eklenir.
    Yabanci(String),
}

impl Kimlik {
    pub fn onaysiz(&self) -> bool {
        matches!(self, Kimlik::KendiHesabi | Kimlik::Guvenilen(_))
    }
}

fn guvenilenler() -> Vec<String> {
    Config::get_option(OPTION_GUVENILEN)
        .split(',')
        .map(|s| s.trim().to_lowercase())
        .filter(|s| !s.is_empty())
        .collect()
}

/// Host tarafı: bilet imzalı kimliği (hesap, kaynak ID, bu bağlantının challenge'ı) doğrular.
/// Bilet, bağlananın hesabını kanıtlar; `my_id` tek başına güvenilmez.
pub fn host_kimlik(bilet: &str, kaynak: &str, challenge: &str) -> Kimlik {
    if bilet.is_empty() {
        return Kimlik::Yok;
    }
    let Some(gelen) = uzak_bilet::hesap_oku(bilet) else {
        return Kimlik::Yok;
    };
    let hedef = Config::get_id();
    let b = uzak_bilet::Beklenen {
        hesap: &gelen,
        hedef: &hedef,
        kaynak,
        challenge,
        simdi: simdi(),
    };
    if let Err(e) = uzak_bilet::dogrula(bilet, &b) {
        log::warn!("Uzak kimlik bileti reddedildi ({:?}), kaynak {}", e, kaynak);
        return Kimlik::Yok;
    }
    let gelen = gelen.to_lowercase();
    let hesap = Config::get_option(OPTION_HESAP);
    if !hesap.is_empty() && hesap.eq_ignore_ascii_case(&gelen) {
        log::info!("Uzak: kendi hesabından bağlantı, kaynak {}", kaynak);
        return Kimlik::KendiHesabi;
    }
    if guvenilenler().contains(&gelen) {
        log::info!("Uzak: güvenilen hesap {}, kaynak {}", gelen, kaynak);
        return Kimlik::Guvenilen(gelen);
    }
    log::info!("Uzak: onay bekleyen hesap {}, kaynak {}", gelen, kaynak);
    Kimlik::Yabanci(gelen)
}

lazy_static::lazy_static! {
    static ref BEKLEYEN: std::sync::Mutex<std::collections::HashMap<i32, String>> = Default::default();
}

/// Onay bekleyen bağlantının hesabını not eder (bağlantı kimliğine göre).
pub fn onay_bekliyor(conn_id: i32, kimlik: &Kimlik) {
    let Kimlik::Yabanci(h) = kimlik else {
        return;
    };
    let mut m = BEKLEYEN.lock().unwrap();
    if m.len() > 64 {
        m.clear();
    }
    m.insert(conn_id, h.clone());
}

/// Bağlantı yöneticisinde "Kabul" edildi: hesap kalıcı olarak güvenilenlere eklenir.
pub fn onaylandi(conn_id: i32) {
    let Some(h) = BEKLEYEN.lock().unwrap().remove(&conn_id) else {
        return;
    };
    let mut l = guvenilenler();
    if !l.contains(&h) {
        l.push(h.clone());
        Config::set_option(OPTION_GUVENILEN.to_owned(), l.join(","));
        log::info!("Uzak: {} güvenilen hesaplara eklendi", h);
    }
}

/// Uzak'ta doğrulama yöntemi her zaman "yalnızca tıklayarak onay": şifre sorulmaz.
pub fn yalniz_onay() -> bool {
    true
}

/// Bağlanan tarafa tam erişim varsayılanı (kendi hesabı, güvenilen ya da kabul edilmiş bağlantılar).
/// Her süreçte başlangıçta çağrılır; DEFAULT_SETTINGS olduğu için kayıtlı ayar varsa o geçerli.
pub fn varsayilanlari_uygula() {
    use base::config::keys;
    let mut d = hbb_common::config::DEFAULT_SETTINGS.write().unwrap();
    d.insert(keys::OPTION_ACCESS_MODE.to_owned(), "full".to_owned());
    d.insert(
        keys::OPTION_ALLOW_REMOTE_CONFIG_MODIFICATION.to_owned(),
        "Y".to_owned(),
    );
    drop(d);
    // Uzak Türkçe: dil seçilmemişse sistem dili yerine Türkçe (Ayarlar > Dil ile değişir).
    hbb_common::config::DEFAULT_LOCAL_SETTINGS
        .write()
        .unwrap()
        .insert("lang".to_owned(), "tr".to_owned());
}

/// Diskte şifreli tutulan yerel ayarlar (RustDesk yapılandırma şifrelemesi, makineye bağlı anahtar).
pub fn gizli_ayar_mi(key: &str) -> bool {
    key == "access_token" || key == "uzak-hesaplar"
}

pub fn sifrele(v: &str) -> String {
    if v.is_empty() {
        return String::new();
    }
    hbb_common::password_security::encrypt_str_or_original(v, "00", usize::MAX)
}

/// Gizli yerel ayarı çözerek okur; eski düz metin değer varsa şifreleyip yeniden yazar.
pub fn gizli_ayar_oku(key: &str) -> String {
    let ham = LocalConfig::get_option(key);
    let (duz, sifreli, _) = hbb_common::password_security::decrypt_str_or_original(&ham, "00");
    if !sifreli && !duz.is_empty() {
        LocalConfig::set_option(key.to_owned(), sifrele(&duz));
    }
    duz
}

pub fn erisim_jetonu() -> String {
    gizli_ayar_oku("access_token")
}

/// Arayüz -> servis güncelleme komutu (IPC). ":kur" öncesi kullanıcının kendi yapılandırma
/// klasörüne işaret bırakılır; güncellemeden sonra açılan tepsi ana pencereyi yeniden açar.
pub fn guncelleme_komutu(komut: &str) -> String {
    #[cfg(not(any(target_os = "android", target_os = "ios")))]
    {
        if komut == "uzak-guncelleme:kur" {
            std::fs::write(Config::path("uzak-yeniden-ac"), b"1").ok();
        }
        match crate::ipc::get_config(komut) {
            Ok(Some(v)) => v,
            _ => String::new(),
        }
    }
    #[cfg(any(target_os = "android", target_os = "ios"))]
    {
        let _ = komut;
        String::new()
    }
}

/// Tepsi açılışında: güncelleme arayüzden başlatıldıysa ana pencereyi geri aç.
#[cfg(not(any(target_os = "android", target_os = "ios")))]
pub fn guncelleme_sonrasi_ac() {
    let yol = Config::path("uzak-yeniden-ac");
    let Ok(m) = std::fs::metadata(&yol) else {
        return;
    };
    std::fs::remove_file(&yol).ok();
    let taze = m
        .modified()
        .ok()
        .and_then(|t| t.elapsed().ok())
        .map_or(false, |d| d.as_secs() < 900);
    if taze {
        log::info!("Uzak: guncelleme sonrasi ana pencere aciliyor");
        crate::run_me::<&str>(vec![]).ok();
    }
}
