//! GameStream HTTP protokolü (moonlight-qt nvhttp/nvpairingmanager davranışının Rust karşılığı).
//! Yalnızca GET + XML. HTTPS'de istemci sertifikası gönderilir, sunucu sertifikası eşleştirmede
//! alınan sertifikaya sabitlenir (CA doğrulaması yok, GameStream böyle çalışır).
use crate::{kimlik::Kimlik, Hata, Sonuc};
use openssl::{
    hash::{hash, MessageDigest},
    pkey::PKey,
    sign::{Signer, Verifier},
    ssl::{SslConnector, SslMethod, SslVerifyMode},
    symm::{Cipher, Crypter, Mode},
    x509::X509,
};
use std::{
    io::{Read, Write},
    net::{TcpStream, ToSocketAddrs},
    time::Duration,
};

pub const HTTP_PORT: u16 = 47989;
pub const HTTPS_PORT: u16 = 47984;

pub struct Sunucu<'a> {
    pub adres: String,
    pub http_port: u16,
    pub https_port: u16,
    pub kimlik: &'a Kimlik,
    /// Eşleştirmede alınan sunucu sertifikası. None ise HTTPS'de sertifika kontrol edilmez.
    pub sunucu_sertifikasi: Option<X509>,
    /// VDS aktarmasında Apollo portlarına eklenen fark (blok tabanı - Apollo tabanı). Doğrudan bağlantıda 0.
    pub port_kaydirma: i32,
}

#[derive(Debug, Clone, Default)]
pub struct SunucuBilgisi {
    pub ad: String,
    pub uygulama_surumu: String,
    pub gfe_surumu: String,
    pub benzersiz: String,
    pub https_port: u16,
    pub eslesmis: bool,
    pub aktif_oyun: u32,
    pub durum: String,
    pub codec_destegi: u32,
    pub max_hevc_piksel: u64,
}

impl SunucuBilgisi {
    pub fn ana_surum(&self) -> u32 {
        self.uygulama_surumu.split('.').next().and_then(|s| s.parse().ok()).unwrap_or(0)
    }
}

#[derive(Debug, Clone)]
pub struct Uygulama {
    pub id: u32,
    pub ad: String,
    pub hdr: bool,
}

#[derive(Debug, Clone)]
pub struct Oturum {
    pub rtsp_url: String,
}

pub struct Baslatma {
    pub uygulama_id: u32,
    pub genislik: u32,
    pub yukseklik: u32,
    pub fps: u32,
    pub ri_anahtar: [u8; 16],
    pub ri_anahtar_id: i32,
    pub ses_yerelde_cal: bool,
    pub surround_bilgisi: u32,
    pub ek_parametreler: String,
}

fn xml_kok(govde: &str) -> Sonuc<roxmltree::Document<'_>> {
    let doc = roxmltree::Document::parse(govde).map_err(|e| Hata::Xml(e.to_string()))?;
    let kok = doc.root_element();
    let kod: u16 = kok.attribute("status_code").and_then(|s| s.parse().ok()).unwrap_or(200);
    if kod != 200 {
        return Err(Hata::Http(kod, kok.attribute("status_message").unwrap_or("").to_owned()));
    }
    Ok(doc)
}

fn alan<'a>(doc: &'a roxmltree::Document, ad: &str) -> Option<&'a str> {
    doc.descendants().find(|n| n.has_tag_name(ad)).and_then(|n| n.text())
}

fn alan_zorunlu<'a>(doc: &'a roxmltree::Document, ad: &str) -> Sonuc<&'a str> {
    alan(doc, ad).ok_or_else(|| Hata::Xml(format!("<{ad}> yok")))
}

fn aes_ecb(anahtar: &[u8; 16], veri: &[u8], sifrele: bool) -> Sonuc<Vec<u8>> {
    let mut girdi = veri.to_vec();
    girdi.resize((veri.len() + 15) / 16 * 16, 0);
    let mut c = Crypter::new(Cipher::aes_128_ecb(), if sifrele { Mode::Encrypt } else { Mode::Decrypt }, anahtar, None)?;
    c.pad(false);
    let mut cikti = vec![0u8; girdi.len() + 16];
    let n = c.update(&girdi, &mut cikti)?;
    let m = c.finalize(&mut cikti[n..])?;
    cikti.truncate(n + m);
    Ok(cikti)
}

fn rastgele<const N: usize>() -> Sonuc<[u8; N]> {
    let mut b = [0u8; N];
    openssl::rand::rand_bytes(&mut b)?;
    Ok(b)
}

impl<'a> Sunucu<'a> {
    pub fn yeni(adres: &str, kimlik: &'a Kimlik) -> Self {
        Sunucu {
            adres: adres.to_owned(),
            http_port: HTTP_PORT,
            https_port: HTTPS_PORT,
            kimlik,
            sunucu_sertifikasi: None,
            port_kaydirma: 0,
        }
    }

    fn host_port(&self, port: u16) -> String {
        if self.adres.contains(':') {
            format!("[{}]:{port}", self.adres)
        } else {
            format!("{}:{port}", self.adres)
        }
    }

    /// `komut?uniqueid=..&uuid=..&<sorgu>` için GET. `zaman_asimi` None = sınırsız (PIN bekleme).
    fn istek(&self, https: bool, komut: &str, sorgu: &str, zaman_asimi: Option<Duration>) -> Sonuc<String> {
        let port = if https { self.https_port } else { self.http_port };
        let hp = self.host_port(port);
        let addr = hp
            .to_socket_addrs()?
            .next()
            .ok_or_else(|| Hata::Io(std::io::Error::new(std::io::ErrorKind::NotFound, "adres cozulemedi")))?;
        let tcp = TcpStream::connect_timeout(&addr, Duration::from_secs(5))?;
        tcp.set_read_timeout(zaman_asimi)?;
        tcp.set_write_timeout(Some(Duration::from_secs(10)))?;
        let yol = format!(
            "/{komut}?uniqueid={}&uuid={}{}{}",
            self.kimlik.benzersiz,
            uuid::Uuid::new_v4().simple(),
            if sorgu.is_empty() { "" } else { "&" },
            sorgu
        );
        let istek = format!("GET {yol} HTTP/1.1\r\nHost: {hp}\r\nConnection: close\r\n\r\n");
        let mut ham = Vec::new();
        if https {
            let mut b = SslConnector::builder(SslMethod::tls_client())?;
            b.set_certificate(&self.kimlik.sertifika)?;
            b.set_private_key(&self.kimlik.anahtar)?;
            match &self.sunucu_sertifikasi {
                Some(sabit) => {
                    let beklenen = sabit.to_der()?;
                    b.set_verify_callback(SslVerifyMode::PEER, move |_, ctx| {
                        // Yalnız yaprak sertifika: eşleştirmede alınanla birebir aynı olmalı.
                        if ctx.error_depth() != 0 {
                            return true;
                        }
                        ctx.current_cert().and_then(|c| c.to_der().ok()).map_or(false, |d| d == beklenen)
                    });
                }
                None => b.set_verify(SslVerifyMode::NONE),
            }
            let mut cfg = b.build().configure()?;
            cfg.set_verify_hostname(false);
            cfg.set_use_server_name_indication(false);
            let mut s = cfg
                .connect(&self.adres, tcp)
                .map_err(|e| Hata::Ssl(e.to_string()))?;
            s.write_all(istek.as_bytes())?;
            oku_hepsi(&mut s, &mut ham)?;
        } else {
            let mut s = tcp;
            s.write_all(istek.as_bytes())?;
            oku_hepsi(&mut s, &mut ham)?;
        }
        let ayir = ham
            .windows(4)
            .position(|w| w == b"\r\n\r\n")
            .ok_or_else(|| Hata::Xml("http yaniti bozuk".into()))?;
        let baslik = String::from_utf8_lossy(&ham[..ayir]).to_string();
        let kod: u16 = baslik.split_whitespace().nth(1).and_then(|s| s.parse().ok()).unwrap_or(0);
        let govde = String::from_utf8_lossy(&ham[ayir + 4..]).to_string();
        if kod != 200 {
            return Err(Hata::Http(kod, govde));
        }
        Ok(govde)
    }

    pub fn bilgi(&self) -> Sonuc<SunucuBilgisi> {
        // Önce HTTPS (eşleşmişsek doğru PairStatus döner), olmazsa HTTP.
        let govde = match self
            .istek(true, "serverinfo", "", Some(Duration::from_secs(5)))
            .and_then(|g| xml_kok(&g).map(|_| ()).map(|_| g))
        {
            Ok(g) => g,
            Err(_) => self.istek(false, "serverinfo", "", Some(Duration::from_secs(5)))?,
        };
        let doc = xml_kok(&govde)?;
        let s = |ad| alan(&doc, ad).unwrap_or("").to_owned();
        Ok(SunucuBilgisi {
            ad: s("hostname"),
            uygulama_surumu: s("appversion"),
            gfe_surumu: s("GfeVersion"),
            benzersiz: s("uniqueid"),
            https_port: s("HttpsPort").parse().unwrap_or(HTTPS_PORT),
            eslesmis: s("PairStatus") == "1",
            aktif_oyun: s("currentgame").parse().unwrap_or(0),
            durum: s("state"),
            codec_destegi: s("ServerCodecModeSupport").parse().unwrap_or(0),
            max_hevc_piksel: s("MaxLumaPixelsHEVC").parse().unwrap_or(0),
        })
    }

    fn pair(&self, https: bool, sorgu: &str, zaman_asimi: Option<Duration>) -> Sonuc<String> {
        let govde = self.istek(https, "pair", &format!("devicename=Uzak&updateState=1&{sorgu}"), zaman_asimi)?;
        xml_kok(&govde)?;
        Ok(govde)
    }

    fn eslesme_iptal(&self) {
        let _ = self.istek(false, "unpair", "", Some(Duration::from_secs(5)));
    }

    /// Eşleştirme. PIN sunucuya ayrıca (Apollo API'si ile) verilmelidir; bu çağrı onu bekler.
    /// Başarılıysa sunucu sertifikası `self.sunucu_sertifikasi`'ne yazılır; çağıran saklamalı.
    pub fn eslestir(&mut self, pin: &str, ana_surum: u32) -> Sonuc<()> {
        let r = self.eslestir_ic(pin, ana_surum);
        if r.is_err() {
            self.eslesme_iptal();
        }
        r
    }

    fn eslestir_ic(&mut self, pin: &str, ana_surum: u32) -> Sonuc<()> {
        let ozet = if ana_surum >= 7 { MessageDigest::sha256() } else { MessageDigest::sha1() };
        let ozet_boy = ozet.size();
        let tuz: [u8; 16] = rastgele()?;
        let mut tp = tuz.to_vec();
        tp.extend_from_slice(pin.as_bytes());
        let mut aes = [0u8; 16];
        aes.copy_from_slice(&hash(ozet, &tp)?[..16]);

        // 1) Sunucu sertifikasını al (sunucu tarafında PIN girilene kadar bekler)
        let g = self.pair(
            false,
            &format!(
                "phrase=getservercert&salt={}&clientcert={}",
                hex::encode_upper(tuz),
                hex::encode_upper(self.kimlik.sertifika_pem()?)
            ),
            Some(Duration::from_secs(30)),
        )?;
        let doc = xml_kok(&g)?;
        if alan(&doc, "paired") != Some("1") {
            return Err(Hata::Eslestirme("sunucu reddetti (zaten eslesme suruyor olabilir)".into()));
        }
        let sunucu_pem = hex::decode(alan_zorunlu(&doc, "plaincert")?).map_err(|e| Hata::Xml(e.to_string()))?;
        let sunucu_cert = X509::from_pem(&sunucu_pem)?;

        // 2) İstemci meydan okuması
        let istemci_meydan: [u8; 16] = rastgele()?;
        let g = self.pair(
            false,
            &format!("clientchallenge={}", hex::encode_upper(aes_ecb(&aes, &istemci_meydan, true)?)),
            Some(Duration::from_secs(10)),
        )?;
        let doc = xml_kok(&g)?;
        if alan(&doc, "paired") != Some("1") {
            return Err(Hata::Eslestirme("clientchallenge reddedildi".into()));
        }
        let yanit = aes_ecb(
            &aes,
            &hex::decode(alan_zorunlu(&doc, "challengeresponse")?).map_err(|e| Hata::Xml(e.to_string()))?,
            false,
        )?;
        if yanit.len() < ozet_boy + 16 {
            return Err(Hata::Eslestirme("challengeresponse kisa".into()));
        }
        let sunucu_yanit_ozeti = &yanit[..ozet_boy];
        let sunucu_meydan = &yanit[ozet_boy..ozet_boy + 16];

        // 3) Sunucu meydan okumasına yanıt
        let istemci_sirri: [u8; 16] = rastgele()?;
        let mut v = sunucu_meydan.to_vec();
        v.extend_from_slice(self.kimlik.sertifika.signature().as_slice());
        v.extend_from_slice(&istemci_sirri);
        let g = self.pair(
            false,
            &format!("serverchallengeresp={}", hex::encode_upper(aes_ecb(&aes, &hash(ozet, &v)?, true)?)),
            Some(Duration::from_secs(10)),
        )?;
        let doc = xml_kok(&g)?;
        if alan(&doc, "paired") != Some("1") {
            return Err(Hata::Eslestirme("serverchallengeresp reddedildi".into()));
        }
        let sunucu_eslesme = hex::decode(alan_zorunlu(&doc, "pairingsecret")?).map_err(|e| Hata::Xml(e.to_string()))?;
        if sunucu_eslesme.len() < 17 {
            return Err(Hata::Eslestirme("pairingsecret kisa".into()));
        }
        let (sunucu_sirri, sunucu_imza) = sunucu_eslesme.split_at(16);

        // Sunucunun imzası gerçekten bu sertifikadan mı?
        let acik = sunucu_cert.public_key()?;
        let mut dog = Verifier::new(MessageDigest::sha256(), &acik)?;
        dog.update(sunucu_sirri)?;
        if !dog.verify(sunucu_imza)? {
            return Err(Hata::Eslestirme("sunucu imzasi gecersiz (araya giren olabilir)".into()));
        }
        // Sunucu PIN'i biliyor mu?
        let mut v = istemci_meydan.to_vec();
        v.extend_from_slice(sunucu_cert.signature().as_slice());
        v.extend_from_slice(sunucu_sirri);
        if &hash(ozet, &v)?[..] != sunucu_yanit_ozeti {
            return Err(Hata::YanlisPin);
        }

        // 4) İstemci eşleştirme sırrı (sır + imza)
        let anahtar = PKey::private_key_from_pem(&self.kimlik.anahtar.private_key_to_pem_pkcs8()?)?;
        let mut im = Signer::new(MessageDigest::sha256(), &anahtar)?;
        im.update(&istemci_sirri)?;
        let mut sir = istemci_sirri.to_vec();
        sir.extend_from_slice(&im.sign_to_vec()?);
        let g = self.pair(
            false,
            &format!("clientpairingsecret={}", hex::encode_upper(sir)),
            Some(Duration::from_secs(10)),
        )?;
        if alan(&xml_kok(&g)?, "paired") != Some("1") {
            return Err(Hata::Eslestirme("clientpairingsecret reddedildi".into()));
        }

        // 5) HTTPS üzerinden son doğrulama
        self.sunucu_sertifikasi = Some(sunucu_cert);
        let g = self.pair(true, "phrase=pairchallenge", Some(Duration::from_secs(10)))?;
        if alan(&xml_kok(&g)?, "paired") != Some("1") {
            self.sunucu_sertifikasi = None;
            return Err(Hata::Eslestirme("pairchallenge reddedildi".into()));
        }
        Ok(())
    }

    pub fn uygulamalar(&self) -> Sonuc<Vec<Uygulama>> {
        let g = self.istek(true, "applist", "", Some(Duration::from_secs(10)))?;
        let doc = xml_kok(&g)?;
        Ok(doc
            .descendants()
            .filter(|n| n.has_tag_name("App"))
            .map(|a| {
                let c = |ad: &str| a.children().find(|n| n.has_tag_name(ad)).and_then(|n| n.text()).unwrap_or("");
                Uygulama { id: c("ID").parse().unwrap_or(0), ad: c("AppTitle").to_owned(), hdr: c("IsHdrSupported") == "1" }
            })
            .collect())
    }

    /// Uygulamayı başlatır (ya da zaten çalışıyorsa devam ettirir) ve RTSP adresini döndürür.
    pub fn baslat(&self, b: &Baslatma, devam: bool) -> Sonuc<Oturum> {
        let sorgu = format!(
            "{}mode={}x{}x{}&additionalStates=1&sops=1&rikey={}&rikeyid={}&localAudioPlayMode={}&surroundAudioInfo={}&remoteControllersBitmap=0&gcmap=0&gcpersist=0{}",
            if devam { String::new() } else { format!("appid={}&", b.uygulama_id) },
            b.genislik,
            b.yukseklik,
            b.fps,
            hex::encode_upper(b.ri_anahtar),
            b.ri_anahtar_id,
            b.ses_yerelde_cal as u8,
            b.surround_bilgisi,
            b.ek_parametreler
        );
        let g = self.istek(true, if devam { "resume" } else { "launch" }, &sorgu, Some(Duration::from_secs(120)))?;
        let doc = xml_kok(&g)?;
        let tamam = alan(&doc, if devam { "resume" } else { "gamesession" }).unwrap_or("0");
        if tamam == "0" {
            return Err(Hata::Akis("sunucu uygulamayi baslatamadi".into()));
        }
        Ok(Oturum { rtsp_url: alan(&doc, "sessionUrl0").unwrap_or("").to_owned() })
    }

    pub fn kapat(&self) -> Sonuc<()> {
        let g = self.istek(true, "cancel", "", Some(Duration::from_secs(30)))?;
        xml_kok(&g)?;
        Ok(())
    }
}

fn oku_hepsi<R: Read>(r: &mut R, ham: &mut Vec<u8>) -> Sonuc<()> {
    let mut buf = [0u8; 16384];
    loop {
        match r.read(&mut buf) {
            Ok(0) => return Ok(()),
            Ok(n) => ham.extend_from_slice(&buf[..n]),
            // TLS kapanışı bildirmeden kopan sunucular: elimizdekiyle devam
            Err(e) if e.kind() == std::io::ErrorKind::ConnectionAborted || e.kind() == std::io::ErrorKind::UnexpectedEof => {
                return Ok(())
            }
            Err(e) => {
                if ham.is_empty() {
                    return Err(e.into());
                }
                return Ok(());
            }
        }
    }
}
