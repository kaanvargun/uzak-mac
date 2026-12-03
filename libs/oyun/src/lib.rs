//! Uzak oyun modu istemcisi.
//! - `ffi`: moonlight-common-c (GPL-3) bağları
//! - `kimlik`: istemci sertifikası (GameStream eşleştirmesi için)
//! - `nvhttp`: sunucu ile HTTP/HTTPS konuşması (serverinfo, pair, applist, launch)
//! - `akis`: LiStartConnection sarmalayıcısı

#![allow(non_upper_case_globals, non_camel_case_types, non_snake_case, dead_code)]

pub mod ffi {
    include!(concat!(env!("OUT_DIR"), "/limelight.rs"));
}

pub use openssl;

pub mod akis;
pub mod aktarma;
pub mod apollo;
pub mod kimlik;
pub mod nvhttp;

#[derive(Debug)]
pub enum Hata {
    Io(std::io::Error),
    Ssl(String),
    Http(u16, String),
    Xml(String),
    Eslestirme(String),
    YanlisPin,
    Akis(String),
}

impl std::fmt::Display for Hata {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Hata::Io(e) => write!(f, "ag hatasi: {e}"),
            Hata::Ssl(e) => write!(f, "tls hatasi: {e}"),
            Hata::Http(k, m) => write!(f, "sunucu {k}: {m}"),
            Hata::Xml(e) => write!(f, "yanit okunamadi: {e}"),
            Hata::Eslestirme(e) => write!(f, "eslestirme: {e}"),
            Hata::YanlisPin => write!(f, "PIN yanlis"),
            Hata::Akis(e) => write!(f, "akis: {e}"),
        }
    }
}
impl std::error::Error for Hata {}
impl From<std::io::Error> for Hata {
    fn from(e: std::io::Error) -> Self {
        Hata::Io(e)
    }
}
impl From<openssl::error::ErrorStack> for Hata {
    fn from(e: openssl::error::ErrorStack) -> Self {
        Hata::Ssl(e.to_string())
    }
}

pub type Sonuc<T> = Result<T, Hata>;
