//! Uzak hesap bağlantı bileti.
//!
//! API (api.vargun.net, /api/uzak/bilet) giriş yapmış kullanıcıya, kendi hesabındaki bir cihaza
//! bağlanmak için Ed25519 ile imzalı kısa ömürlü bir bilet verir. Biçim:
//! `base64(yük_json) "." base64(imza)`, yük: `{"v":1,"u":hesap,"s":kaynak_id,"t":hedef_id,
//! "c":challenge,"i":verildiği_an,"e":bitiş}`. `c`, host'un bu bağlantı için ürettiği tek
//! kullanımlık challenge'dır (Hash mesajı); bu yüzden bilet başka bir bağlantıda tekrar kullanılamaz.
//! Host bileti ancak her alan tutarsa kabul eder; aksi halde normal şifre/onay akışı sürer.

use hbb_common::{
    base64::{engine::general_purpose::STANDARD, Engine},
    serde_json,
    sodiumoxide::crypto::sign,
};
use std::convert::TryFrom;

/// Canlı API'nin bilet açık anahtarı (gizli eşi yalnız Cloudflare worker secret'ında).
pub const ACIK_ANAHTAR: &str = "AEgYPjRzGZZ5q81R/sfHEP6/vRZEs4v7EJbC0Vl71Rs=";

/// İzin verilen en uzun bilet ömrü (sn) ve saat farkı payı.
const EN_UZUN_OMUR: u64 = 600;
// Bilet bağlantıya özel challenge'a bağlı (tekrar kullanılamaz); host saati günlerce sapık olabiliyor.
const SAAT_PAYI: u64 = 3 * 24 * 3600;

#[derive(Debug, PartialEq, Eq, Clone, Copy)]
pub enum Red {
    Bicim,
    Imza,
    Surum,
    Hesap,
    Hedef,
    Kaynak,
    Challenge,
    SuresiDoldu,
    Zaman,
}

/// Host'un beklediği değerler.
pub struct Beklenen<'a> {
    /// Host'ta giriş yapılmış hesap adı.
    pub hesap: &'a str,
    /// Host'un kendi ID'si.
    pub hedef: &'a str,
    /// Bağlanan eşin bildirdiği ID (LoginRequest.my_id).
    pub kaynak: &'a str,
    /// Host'un bu bağlantıya gönderdiği challenge.
    pub challenge: &'a str,
    /// Şimdiki zaman (unix sn).
    pub simdi: u64,
}

fn str_alan<'a>(v: &'a serde_json::Value, ad: &str) -> &'a str {
    v.get(ad).and_then(|x| x.as_str()).unwrap_or("")
}

/// Bileti verilen açık anahtarla doğrular.
pub fn dogrula_anahtarla(bilet: &str, b: &Beklenen, acik: &[u8]) -> Result<(), Red> {
    if bilet.len() > 4096 {
        return Err(Red::Bicim);
    }
    let mut p = bilet.split('.');
    let (Some(y), Some(i), None) = (p.next(), p.next(), p.next()) else {
        return Err(Red::Bicim);
    };
    let yuk = STANDARD.decode(y).map_err(|_| Red::Bicim)?;
    let imza = STANDARD.decode(i).map_err(|_| Red::Bicim)?;
    let pk = sign::PublicKey::from_slice(acik).ok_or(Red::Imza)?;
    let imza = sign::Signature::try_from(&imza[..]).map_err(|_| Red::Imza)?;
    if !sign::verify_detached(&imza, &yuk, &pk) {
        return Err(Red::Imza);
    }
    let v: serde_json::Value = serde_json::from_slice(&yuk).map_err(|_| Red::Bicim)?;
    if v.get("v").and_then(|x| x.as_u64()) != Some(1) {
        return Err(Red::Surum);
    }
    let hesap = str_alan(&v, "u");
    if b.hesap.is_empty() || hesap.is_empty() || !hesap.eq_ignore_ascii_case(b.hesap) {
        return Err(Red::Hesap);
    }
    if b.hedef.is_empty() || str_alan(&v, "t") != b.hedef {
        return Err(Red::Hedef);
    }
    if b.kaynak.is_empty() || str_alan(&v, "s") != b.kaynak {
        return Err(Red::Kaynak);
    }
    if b.challenge.is_empty() || str_alan(&v, "c") != b.challenge {
        return Err(Red::Challenge);
    }
    let (Some(verilis), Some(bitis)) = (
        v.get("i").and_then(|x| x.as_u64()),
        v.get("e").and_then(|x| x.as_u64()),
    ) else {
        return Err(Red::Bicim);
    };
    if bitis <= verilis || bitis - verilis > EN_UZUN_OMUR || verilis > b.simdi + SAAT_PAYI {
        return Err(Red::Zaman);
    }
    if b.simdi > bitis + SAAT_PAYI {
        return Err(Red::SuresiDoldu);
    }
    Ok(())
}

/// Biletteki hesap adını İMZAYI DOĞRULAMADAN okur; yalnız `dogrula`ya beklenen hesap olarak
/// vermek için kullanılır (imza orada doğrulanır).
pub fn hesap_oku(bilet: &str) -> Option<String> {
    if bilet.len() > 4096 {
        return None;
    }
    let y = bilet.split('.').next()?;
    let yuk = STANDARD.decode(y).ok()?;
    let v: serde_json::Value = serde_json::from_slice(&yuk).ok()?;
    let u = str_alan(&v, "u");
    (!u.is_empty()).then(|| u.to_owned())
}

/// Bileti gömülü canlı açık anahtarla doğrular.
pub fn dogrula(bilet: &str, b: &Beklenen) -> Result<(), Red> {
    let acik = STANDARD.decode(ACIK_ANAHTAR).map_err(|_| Red::Imza)?;
    dogrula_anahtarla(bilet, b, &acik)
}

#[cfg(test)]
mod tests {
    use super::*;

    // Yerel worker'ın (wrangler dev) TEST anahtarıyla imzaladığı gerçek bilet; canlı anahtar değil.
    const DEV_ACIK: &str = "TMb3v1go16HegwZGoQoAQGZ0bndD//wMs1jNBTNXr5o=";
    const FIKSTUR: &str = "eyJ2IjoxLCJ1IjoiRmlrc3R1ciIsInMiOiIxMTExMTExMTEiLCJ0IjoiMjIyMjIyMjIyIiwiYyI6Ilh5MTJBYiIsImkiOjE3OTUyODE4OTUsImUiOjE3OTUyODIwMTV9.hnRiDTP6pJqFehAbW0PVE2jLtpw9xw3YyP2msGjGSaZhAIQtHXISDHErXPauSqq/jk4AmG4wQQrh04GBhd7TDw==";
    const VERILIS: u64 = 1795281895;

    fn bek(simdi: u64) -> Beklenen<'static> {
        Beklenen {
            hesap: "fikstur",
            hedef: "222222222",
            kaynak: "111111111",
            challenge: "Xy12Ab",
            simdi,
        }
    }
    fn dev() -> Vec<u8> {
        STANDARD.decode(DEV_ACIK).unwrap()
    }

    #[test]
    fn worker_bileti_gecerli() {
        assert_eq!(dogrula_anahtarla(FIKSTUR, &bek(VERILIS + 5), &dev()), Ok(()));
    }

    #[test]
    fn canli_anahtar_dev_biletini_reddeder() {
        assert_eq!(dogrula(FIKSTUR, &bek(VERILIS + 5)), Err(Red::Imza));
    }

    #[test]
    fn suresi_dolmus() {
        assert_eq!(
            dogrula_anahtarla(FIKSTUR, &bek(VERILIS + 121 + SAAT_PAYI), &dev()),
            Err(Red::SuresiDoldu)
        );
        assert_eq!(
            dogrula_anahtarla(FIKSTUR, &bek(VERILIS - 1000 - SAAT_PAYI), &dev()),
            Err(Red::Zaman)
        );
    }

    #[test]
    fn alan_uyusmazliklari() {
        let k = dev();
        let t = VERILIS + 5;
        let mut b = bek(t);
        b.hesap = "baskasi";
        assert_eq!(dogrula_anahtarla(FIKSTUR, &b, &k), Err(Red::Hesap));
        let mut b = bek(t);
        b.hesap = "";
        assert_eq!(dogrula_anahtarla(FIKSTUR, &b, &k), Err(Red::Hesap));
        let mut b = bek(t);
        b.hedef = "333333333";
        assert_eq!(dogrula_anahtarla(FIKSTUR, &b, &k), Err(Red::Hedef));
        let mut b = bek(t);
        b.kaynak = "999999999";
        assert_eq!(dogrula_anahtarla(FIKSTUR, &b, &k), Err(Red::Kaynak));
        let mut b = bek(t);
        b.challenge = "baska1";
        assert_eq!(dogrula_anahtarla(FIKSTUR, &b, &k), Err(Red::Challenge));
    }

    #[test]
    fn sahte_ve_bozuk() {
        let k = dev();
        let t = VERILIS + 5;
        let (y, i) = FIKSTUR.split_once('.').unwrap();
        // yükü değiştir (hesap adı), imza aynı
        let mut yuk = STANDARD.decode(y).unwrap();
        let s = String::from_utf8(yuk.clone()).unwrap().replace("Fikstur", "Saldirg");
        yuk = s.into_bytes();
        let sahte = format!("{}.{}", STANDARD.encode(&yuk), i);
        let mut b = bek(t);
        b.hesap = "saldirg";
        assert_eq!(dogrula_anahtarla(&sahte, &b, &k), Err(Red::Imza));
        // kendi anahtarıyla imzalanmış bilet (saldırgan anahtarı)
        let (_, sk) = sign::gen_keypair();
        let sig = sign::sign_detached(&STANDARD.decode(y).unwrap(), &sk);
        let sahte2 = format!("{}.{}", y, STANDARD.encode(sig.to_bytes()));
        assert_eq!(dogrula_anahtarla(&sahte2, &bek(t), &k), Err(Red::Imza));
        // biçim
        assert_eq!(dogrula_anahtarla("", &bek(t), &k), Err(Red::Bicim));
        assert_eq!(dogrula_anahtarla("abc", &bek(t), &k), Err(Red::Bicim));
        assert_eq!(dogrula_anahtarla("a.b.c", &bek(t), &k), Err(Red::Bicim));
        assert_eq!(dogrula_anahtarla(&format!("{y}."), &bek(t), &k), Err(Red::Imza));
    }

    #[test]
    fn hesap_oku_imzasiz_okur_dogrulama_ayri() {
        assert_eq!(hesap_oku(FIKSTUR).as_deref(), Some("Fikstur"));
        assert_eq!(hesap_oku("abc"), None);
        // okunan hesapla doğrulama: imza yine zorunlu
        let u = hesap_oku(FIKSTUR).unwrap();
        let b = Beklenen {
            hesap: &u,
            ..bek(VERILIS + 5)
        };
        assert_eq!(dogrula_anahtarla(FIKSTUR, &b, &dev()), Ok(()));
        assert_eq!(dogrula(FIKSTUR, &b), Err(Red::Imza));
    }

    #[test]
    fn kendi_anahtariyla_tam_dongu() {
        let (pk, sk) = sign::gen_keypair();
        let yuk = br#"{"v":1,"u":"Ali","s":"1","t":"2","c":"ch","i":100,"e":220}"#;
        let sig = sign::sign_detached(yuk, &sk);
        let bilet = format!("{}.{}", STANDARD.encode(yuk), STANDARD.encode(sig.to_bytes()));
        let b = Beklenen { hesap: "ali", hedef: "2", kaynak: "1", challenge: "ch", simdi: 150 };
        assert_eq!(dogrula_anahtarla(&bilet, &b, &pk.0[..]), Ok(()));
        // sürüm 2 reddedilir
        let yuk2 = br#"{"v":2,"u":"Ali","s":"1","t":"2","c":"ch","i":100,"e":220}"#;
        let sig2 = sign::sign_detached(yuk2, &sk);
        let bilet2 = format!("{}.{}", STANDARD.encode(yuk2), STANDARD.encode(sig2.to_bytes()));
        assert_eq!(dogrula_anahtarla(&bilet2, &b, &pk.0[..]), Err(Red::Surum));
        // aşırı uzun ömür reddedilir
        let yuk3 = br#"{"v":1,"u":"Ali","s":"1","t":"2","c":"ch","i":100,"e":100000}"#;
        let sig3 = sign::sign_detached(yuk3, &sk);
        let bilet3 = format!("{}.{}", STANDARD.encode(yuk3), STANDARD.encode(sig3.to_bytes()));
        assert_eq!(dogrula_anahtarla(&bilet3, &b, &pk.0[..]), Err(Red::Zaman));
    }
}
