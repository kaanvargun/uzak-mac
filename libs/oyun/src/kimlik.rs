//! İstemci kimliği: kendinden imzalı RSA-2048 sertifika + benzersiz kimlik.
//! Bir kez üretilir, klasöre PEM olarak yazılır; eşleştirme bu sertifikaya bağlıdır.
use crate::Sonuc;
use openssl::{
    asn1::Asn1Time,
    bn::{BigNum, MsbOption},
    hash::MessageDigest,
    pkey::{PKey, Private},
    rsa::Rsa,
    x509::{X509Builder, X509NameBuilder, X509},
};
use std::path::Path;

pub struct Kimlik {
    pub sertifika: X509,
    pub anahtar: PKey<Private>,
    /// GameStream `uniqueid` (16 hex). Sunucu istemciyi sertifikadan tanır; bu alan sabit kalsın yeter.
    pub benzersiz: String,
}

impl Kimlik {
    pub fn yukle_ya_da_uret(klasor: &Path) -> Sonuc<Self> {
        let (c, k, u) = (klasor.join("istemci.crt"), klasor.join("istemci.key"), klasor.join("istemci.id"));
        if c.exists() && k.exists() && u.exists() {
            return Ok(Kimlik {
                sertifika: X509::from_pem(&std::fs::read(&c)?)?,
                anahtar: PKey::private_key_from_pem(&std::fs::read(&k)?)?,
                benzersiz: std::fs::read_to_string(&u)?.trim().to_owned(),
            });
        }
        let kimlik = Self::uret()?;
        std::fs::create_dir_all(klasor)?;
        std::fs::write(&c, kimlik.sertifika.to_pem()?)?;
        std::fs::write(&k, kimlik.anahtar.private_key_to_pem_pkcs8()?)?;
        std::fs::write(&u, &kimlik.benzersiz)?;
        Ok(kimlik)
    }

    pub fn uret() -> Sonuc<Self> {
        let anahtar = PKey::from_rsa(Rsa::generate(2048)?)?;
        let mut ad = X509NameBuilder::new()?;
        ad.append_entry_by_text("CN", "NVIDIA GameStream Client")?;
        let ad = ad.build();
        let mut b = X509Builder::new()?;
        b.set_version(2)?;
        let mut seri = BigNum::new()?;
        seri.rand(64, MsbOption::MAYBE_ZERO, false)?;
        b.set_serial_number(&*seri.to_asn1_integer()?)?;
        b.set_subject_name(&ad)?;
        b.set_issuer_name(&ad)?;
        b.set_pubkey(&anahtar)?;
        b.set_not_before(&*Asn1Time::days_from_now(0)?)?;
        b.set_not_after(&*Asn1Time::days_from_now(365 * 20)?)?;
        b.sign(&anahtar, MessageDigest::sha256())?;
        let mut id = [0u8; 8];
        openssl::rand::rand_bytes(&mut id)?;
        Ok(Kimlik { sertifika: b.build(), anahtar, benzersiz: hex::encode_upper(id) })
    }

    pub fn sertifika_pem(&self) -> Sonuc<Vec<u8>> {
        Ok(self.sertifika.to_pem()?)
    }
}
