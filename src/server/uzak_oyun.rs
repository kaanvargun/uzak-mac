//! Uzak: izle modunda ortak kalem + mini oyunlar (XOX, taş-kağıt-makas, çiz-tahmin et).
//! Kanal: izle sohbeti. Mesaj metni ONEK + JSON. İzleyici -> host: Misc.chat_message (uzak_izle::suz 500 kr kırpar).
//! Paylaşan (CM penceresi) -> host: ipc ChatMessage. Host -> izleyici: chat_message, host -> CM: ipc ChatMessage.
//! Durumun tek sahibi burası; istemciler yalnız gösterir. Tasarım: context/cizim-oyun.md
use super::connection::ConnInner;
use super::service::Subscriber;
use crate::ipc;
use base::message_proto::{ChatMessage, Message, Misc};
use hbb_common::tokio::sync::mpsc::UnboundedSender;
use serde_json::{json, Value};
use std::{
    collections::{HashMap, HashSet},
    sync::{Arc, Mutex},
    time::{Duration, Instant},
};

pub const ONEK: &str = "\u{1}uz";
/// Paylaşanın oyundaki kimliği (izleyici kimlikleri bağlanan tarafın Uzak ID'si).
const HOST: &str = "h";
const CIZGI_EN_COK: usize = 3000;
const NOKTA_EN_COK: usize = 4000; // bir çizgide (x,y) çifti
const TUR_SURESI: Duration = Duration::from_secs(80);

struct Kanal {
    conn: ConnInner,
    cm: UnboundedSender<ipc::Data>,
    kimlik: String,
    ad: String,
}

struct Cizgi {
    g: u32,
    sahip: i32, // bağlantı; paylaşan 0
    i: u32,     // sahibin yerel numarası
    r: u8,
    k: u8,
    n: Vec<u16>,
}

#[derive(Default)]
struct Xox {
    tahta: [u8; 9],
    rakip: Option<String>,
    sira: u8, // 1 = X (paylaşan), 2 = O (rakip)
    ilk: u8,  // bu eli başlayan
    bitti: bool,
    hat: Option<[usize; 3]>,
}

#[derive(Default)]
struct Tkm {
    rakip: Option<String>,
    host: Option<u8>,
    misafir: Option<u8>,
    acik: bool,
    skor: (u32, u32),
}

#[derive(Default)]
struct Ciz {
    cizen: Option<String>,
    kelime: String,
    bitis: Option<Instant>,
    bilenler: HashSet<String>,
    puan: HashMap<String, u32>,
    tahminler: Vec<(String, String)>,
    son: String, // son turun sonucu
}

#[derive(Default)]
struct Durum {
    kanallar: HashMap<i32, Kanal>,
    cizgiler: Vec<Cizgi>,
    sonraki: u32,
    xox: Xox,
    tkm: Tkm,
    ciz: Ciz,
    kelime_sira: usize,
}

lazy_static::lazy_static! {
    static ref DURUM: Mutex<Durum> = Default::default();
}

fn sohbet(metin: String) -> Arc<Message> {
    let mut m = Misc::new();
    m.set_chat_message(ChatMessage {
        text: metin,
        ..Default::default()
    });
    let mut msg = Message::new();
    msg.set_misc(m);
    Arc::new(msg)
}

fn metin(v: &Value) -> String {
    format!("{ONEK}{v}")
}

impl Durum {
    fn ad(&self, kimlik: &str) -> String {
        if kimlik == HOST {
            return "Paylaşan".into();
        }
        self.kanallar
            .values()
            .find(|k| k.kimlik == kimlik)
            .map(|k| if k.ad.is_empty() { k.kimlik.clone() } else { k.ad.clone() })
            .unwrap_or_else(|| kimlik.to_owned())
    }

    fn izleyiciye(&mut self, id: i32, v: &Value) {
        if let Some(k) = self.kanallar.get_mut(&id) {
            k.conn.send(sohbet(metin(v)));
        }
    }

    fn izleyicilere(&mut self, v: &Value) {
        let m = sohbet(metin(v));
        for k in self.kanallar.values_mut() {
            k.conn.send(m.clone());
        }
    }

    fn cm_e(&self, v: &Value) {
        if let Some(k) = self.kanallar.values().next() {
            k.cm.send(ipc::Data::ChatMessage { text: metin(v) }).ok();
        }
        katman::cizim(v);
    }

    fn cizgi_json(c: &Cizgi) -> Value {
        json!({ "g": c.g, "o": c.sahip, "i": c.i, "r": c.r, "k": c.k, "n": c.n })
    }

    /// Oyun durumu; çiz-tahmin kelimesi yalnız çizene açık.
    fn oyun_json(&self, icin: &str) -> Value {
        let x = &self.xox;
        let t = &self.tkm;
        let c = &self.ciz;
        let kalan = c
            .bitis
            .map(|b| b.saturating_duration_since(Instant::now()).as_secs())
            .unwrap_or(0);
        let cizen_mi = c.cizen.as_deref() == Some(icin);
        let kelime = if c.cizen.is_none() {
            String::new()
        } else if cizen_mi || c.bilenler.contains(icin) {
            c.kelime.clone()
        } else {
            c.kelime
                .chars()
                .map(|h| if h == ' ' { "  ".to_string() } else { "_ ".to_string() })
                .collect::<String>()
                .trim_end()
                .to_owned()
        };
        let mut puan: Vec<_> = c.puan.iter().map(|(k, p)| json!([self.ad(k), p])).collect();
        puan.sort_by(|a, b| b[1].as_u64().cmp(&a[1].as_u64()));
        json!({
            "t": "oyun",
            "ben": icin,
            "xox": {
                "tahta": x.tahta, "sira": x.sira, "bitti": x.bitti, "hat": x.hat,
                "rakip": x.rakip, "rakipAd": x.rakip.as_deref().map(|r| self.ad(r)),
            },
            "tkm": {
                "rakip": t.rakip, "rakipAd": t.rakip.as_deref().map(|r| self.ad(r)),
                "hostSecti": t.host.is_some(), "misafirSecti": t.misafir.is_some(),
                "acik": t.acik,
                "host": if t.acik || icin == HOST { t.host } else { None },
                "misafir": if t.acik || t.rakip.as_deref() == Some(icin) { t.misafir } else { None },
                "skor": [t.skor.0, t.skor.1],
            },
            "ciz": {
                "cizen": c.cizen, "cizenAd": c.cizen.as_deref().map(|r| self.ad(r)),
                "kelime": kelime, "kalan": kalan, "bildi": c.bilenler.contains(icin),
                "puan": puan, "tahminler": c.tahminler.iter().map(|(k, m)| json!([k, m])).collect::<Vec<_>>(),
                "son": c.son,
            },
        })
    }

    fn oyun_yay(&mut self) {
        let ids: Vec<(i32, String)> =
            self.kanallar.iter().map(|(id, k)| (*id, k.kimlik.clone())).collect();
        for (id, kimlik) in ids {
            let v = self.oyun_json(&kimlik);
            self.izleyiciye(id, &v);
        }
        let v = self.oyun_json(HOST);
        self.cm_e(&v);
    }

    fn kimlik(&self, conn: i32) -> String {
        if conn == 0 {
            return HOST.into();
        }
        self.kanallar.get(&conn).map(|k| k.kimlik.clone()).unwrap_or_default()
    }

    fn tur_bitir(&mut self, neden: &str) {
        let c = &mut self.ciz;
        if c.cizen.is_none() {
            return;
        }
        c.son = format!("{neden} Kelime: {}", c.kelime);
        c.cizen = None;
        c.bitis = None;
        c.bilenler.clear();
    }

    fn sure_denetle(&mut self) -> bool {
        if self.ciz.bitis.is_some_and(|b| Instant::now() >= b) {
            self.tur_bitir("Süre bitti!");
            return true;
        }
        false
    }

    fn temizle(&mut self) {
        self.cizgiler.clear();
        self.izleyicilere(&json!({ "t": "temizle" }));
        self.cm_e(&json!({ "t": "temizle" }));
    }
}

/// Türkçe büyük/küçük harf ve boşluk farkını yok say.
fn sade(s: &str) -> String {
    s.trim()
        .chars()
        .map(|c| match c {
            'I' => 'ı',
            'İ' => 'i',
            c => c.to_lowercase().next().unwrap_or(c),
        })
        .filter(|c| !c.is_whitespace())
        .collect()
}

fn xox_hat(t: &[u8; 9]) -> Option<[usize; 3]> {
    const H: [[usize; 3]; 8] = [
        [0, 1, 2], [3, 4, 5], [6, 7, 8], [0, 3, 6], [1, 4, 7], [2, 5, 8], [0, 4, 8], [2, 4, 6],
    ];
    H.into_iter().find(|h| t[h[0]] != 0 && t[h[0]] == t[h[1]] && t[h[1]] == t[h[2]])
}

/// Taş(0) kağıt(1) makas(2): kazanan 1 = ilk, 2 = ikinci, 0 = berabere.
fn tkm_sonuc(a: u8, b: u8) -> u8 {
    if a == b {
        0
    } else if (a + 1) % 3 == b {
        2
    } else {
        1
    }
}

const KELIMELER: &[&str] = &[
    "elma", "ev", "araba", "kedi", "köpek", "güneş", "ay", "yıldız", "ağaç", "çiçek", "balık", "kuş",
    "uçak", "gemi", "bisiklet", "top", "şemsiye", "gözlük", "saat", "telefon", "bilgisayar", "kalem",
    "kitap", "masa", "sandalye", "kapı", "pencere", "anahtar", "kalp", "bulut", "yağmur", "kar",
    "kardan adam", "dağ", "deniz", "köprü", "tren", "otobüs", "roket", "robot", "dinozor", "fil",
    "zürafa", "aslan", "tavşan", "kaplumbağa", "yılan", "örümcek", "kelebek", "arı", "pizza",
    "hamburger", "dondurma", "pasta", "muz", "çilek", "karpuz", "havuç", "mantar", "ekmek",
    "çay", "kahve", "şapka", "ayakkabı", "çorap", "tişört", "gitar", "davul", "piyano", "mikrofon",
    "kamera", "televizyon", "lamba", "yatak", "küvet", "diş fırçası", "makas", "çekiç", "merdiven",
    "çadır", "kale", "taç", "kılıç", "hazine", "korsan", "hayalet", "uzaylı", "gökkuşağı", "şimşek",
    "volkan", "ada", "palmiye", "kum saati", "mum", "hediye", "balon", "uçurtma", "salıncak",
    "kaykay", "futbol", "basketbol", "kupa", "madalya", "ampul", "pil", "mıknatıs", "pusula",
    "harita", "bayrak", "deniz kızı", "ejderha", "penguen", "baykuş", "ahtapot", "yengeç", "kartopu",
];

/// İzleyici izle girişini bitirdi: yetenekleri ve tüm durumu gönder.
pub fn katil(id: i32, conn: ConnInner, cm: UnboundedSender<ipc::Data>, kimlik: String, ad: String) {
    let mut d = DURUM.lock().unwrap();
    d.kanallar.insert(id, Kanal { conn, cm, kimlik: kimlik.clone(), ad });
    d.izleyiciye(id, &json!({ "t": "merhaba", "ben": id, "kalem": 1, "oyun": ["xox", "tkm", "ciz"] }));
    let hepsi: Vec<Value> = d.cizgiler.iter().map(Durum::cizgi_json).collect();
    d.izleyiciye(id, &json!({ "t": "hepsi", "c": hepsi }));
    d.oyun_yay();
    katman::alan_yenile();
}

pub fn ayril(id: i32) {
    let mut d = DURUM.lock().unwrap();
    let Some(k) = d.kanallar.remove(&id) else {
        return;
    };
    // Aynı izleyici başka bağlantıyla (P2P devri) duruyorsa oyunu bozma.
    if d.kanallar.values().any(|o| o.kimlik == k.kimlik) {
        return;
    }
    if d.ciz.cizen.as_deref() == Some(&k.kimlik) {
        d.tur_bitir("Çizen ayrıldı.");
    }
    if d.kanallar.is_empty() {
        katman::kapat();
        let sonraki = d.sonraki;
        *d = Durum { sonraki, ..Default::default() };
        return;
    }
    d.oyun_yay();
}

/// conn: izleyici bağlantısı, paylaşan için 0.
pub fn isle(conn: i32, j: &str) {
    let Ok(v) = serde_json::from_str::<Value>(j) else {
        return;
    };
    let mut d = DURUM.lock().unwrap();
    if conn != 0 && !d.kanallar.contains_key(&conn) {
        return;
    }
    let kim = d.kimlik(conn);
    let sayi = |a: &str| v.get(a).and_then(|x| x.as_u64());
    match v.get("t").and_then(|t| t.as_str()).unwrap_or("") {
        // Çizgi parçası: {t:"c", i, r, k, n:[x,y,...]} (0..1000)
        "c" => {
            let (Some(i), Some(n)) = (sayi("i"), v.get("n").and_then(|n| n.as_array())) else {
                return;
            };
            let yeni: Vec<u16> = n.iter().filter_map(|x| x.as_u64()).map(|x| x.min(1000) as u16).collect();
            if yeni.len() % 2 != 0 {
                return;
            }
            let i = i as u32;
            let r = sayi("r").unwrap_or(0).min(15) as u8;
            let k = sayi("k").unwrap_or(1).min(3) as u8;
            let var = d.cizgiler.iter().position(|c| c.sahip == conn && c.i == i);
            let idx = match var {
                Some(x) => x,
                None => {
                    if d.cizgiler.len() >= CIZGI_EN_COK {
                        d.cizgiler.remove(0);
                    }
                    d.sonraki += 1;
                    let g = d.sonraki;
                    d.cizgiler.push(Cizgi { g, sahip: conn, i, r, k, n: Vec::new() });
                    d.cizgiler.len() - 1
                }
            };
            let c = &mut d.cizgiler[idx];
            let yer = (NOKTA_EN_COK * 2).saturating_sub(c.n.len());
            let yeni = &yeni[..yeni.len().min(yer) & !1];
            if yeni.is_empty() {
                return;
            }
            c.n.extend_from_slice(yeni);
            let olay = json!({ "t": "c", "g": c.g, "o": conn, "i": i, "r": c.r, "k": c.k, "n": yeni });
            d.izleyicilere(&olay);
            d.cm_e(&olay);
        }
        // Silgi: {t:"sil", rr:yarıçap, n:[x,y,...]} — dokunduğu her çizgi gider (herkesin).
        "sil" => {
            let Some(n) = v.get("n").and_then(|n| n.as_array()) else {
                return;
            };
            let p: Vec<i64> = n.iter().filter_map(|x| x.as_i64()).take(400).collect();
            let rr = sayi("rr").unwrap_or(20).clamp(5, 80) as i64;
            let mut giden = Vec::new();
            d.cizgiler.retain(|c| {
                let deg = p.chunks_exact(2).any(|q| {
                    c.n.chunks_exact(2).any(|z| {
                        let (dx, dy) = (z[0] as i64 - q[0], z[1] as i64 - q[1]);
                        dx * dx + dy * dy <= rr * rr
                    })
                });
                if deg {
                    giden.push(c.g);
                }
                !deg
            });
            if !giden.is_empty() {
                let olay = json!({ "t": "s", "g": giden });
                d.izleyicilere(&olay);
                d.cm_e(&olay);
            }
        }
        "geri" => {
            if let Some(x) = d.cizgiler.iter().rposition(|c| c.sahip == conn) {
                let g = d.cizgiler.remove(x).g;
                let olay = json!({ "t": "s", "g": [g] });
                d.izleyicilere(&olay);
                d.cm_e(&olay);
            }
        }
        "temizle" => d.temizle(),
        "xox" => {
            let a = v.get("a").and_then(|a| a.as_str()).unwrap_or("");
            match a {
                // İzleyici rakip olur (süren başka maç yoksa).
                "oyna" => {
                    if conn == 0 {
                        return;
                    }
                    let x = &d.xox;
                    let suruyor = !x.bitti && x.tahta.iter().any(|h| *h != 0);
                    if x.rakip.is_some() && x.rakip.as_deref() != Some(&kim) && suruyor {
                        return;
                    }
                    d.xox = Xox { rakip: Some(kim.clone()), sira: 1, ilk: 1, ..Default::default() };
                }
                // Paylaşan ya da rakip yeni el açar; başlayan sırayla değişir.
                "yeni" => {
                    let x = &d.xox;
                    if x.rakip.is_none() || (conn != 0 && x.rakip.as_deref() != Some(&kim)) {
                        return;
                    }
                    let ilk = if x.ilk == 1 { 2 } else { 1 };
                    let rakip = d.xox.rakip.take();
                    d.xox = Xox { rakip, sira: ilk, ilk, ..Default::default() };
                }
                "hamle" => {
                    let Some(h) = sayi("h").map(|h| h as usize).filter(|h| *h < 9) else {
                        return;
                    };
                    let x = &mut d.xox;
                    let benim = if conn == 0 { 1 } else if x.rakip.as_deref() == Some(&kim) { 2 } else { 0 };
                    if x.bitti || benim == 0 || x.sira != benim || x.tahta[h] != 0 || x.rakip.is_none() {
                        return;
                    }
                    x.tahta[h] = benim;
                    x.hat = xox_hat(&x.tahta);
                    x.bitti = x.hat.is_some() || x.tahta.iter().all(|h| *h != 0);
                    x.sira = 3 - benim;
                }
                _ => return,
            }
            d.oyun_yay();
        }
        "tkm" => {
            let a = v.get("a").and_then(|a| a.as_str()).unwrap_or("");
            match a {
                "oyna" => {
                    if conn == 0 {
                        return;
                    }
                    let t = &mut d.tkm;
                    // Süren turu (biri seçmiş, henüz açılmamış) başkası bölemez.
                    let suruyor = !t.acik && (t.host.is_some() || t.misafir.is_some());
                    if t.rakip.as_deref() != Some(&kim) && !(t.rakip.is_some() && suruyor) {
                        *t = Tkm { rakip: Some(kim.clone()), ..Default::default() };
                    }
                }
                "sec" => {
                    let Some(s) = sayi("s").filter(|s| *s < 3).map(|s| s as u8) else {
                        return;
                    };
                    let t = &mut d.tkm;
                    if t.rakip.is_none() || t.acik {
                        return;
                    }
                    if conn == 0 {
                        t.host.get_or_insert(s);
                    } else if t.rakip.as_deref() == Some(&kim) {
                        t.misafir.get_or_insert(s);
                    } else {
                        return;
                    }
                    if let (Some(h), Some(m)) = (t.host, t.misafir) {
                        t.acik = true;
                        match tkm_sonuc(h, m) {
                            1 => t.skor.0 += 1,
                            2 => t.skor.1 += 1,
                            _ => {}
                        }
                    }
                }
                "tur" => {
                    let t = &mut d.tkm;
                    let benim = conn == 0 || t.rakip.as_deref() == Some(&kim);
                    if !benim || !t.acik {
                        return;
                    }
                    t.host = None;
                    t.misafir = None;
                    t.acik = false;
                }
                _ => return,
            }
            d.oyun_yay();
        }
        "ciz" => {
            d.sure_denetle();
            let a = v.get("a").and_then(|a| a.as_str()).unwrap_or("");
            match a {
                // İsteyen çizer (paylaşan da).
                "basla" => {
                    if d.ciz.cizen.is_some() {
                        return;
                    }
                    let tohum = std::time::SystemTime::now()
                        .duration_since(std::time::UNIX_EPOCH)
                        .map(|t| t.subsec_nanos() as usize)
                        .unwrap_or(0);
                    d.kelime_sira = (d.kelime_sira + 1 + tohum % 17) % KELIMELER.len();
                    let kelime = KELIMELER[d.kelime_sira].to_owned();
                    let c = &mut d.ciz;
                    c.cizen = Some(kim.clone());
                    c.kelime = kelime;
                    c.bitis = Some(Instant::now() + TUR_SURESI);
                    c.bilenler.clear();
                    c.tahminler.clear();
                    c.son.clear();
                    d.temizle();
                }
                "tahmin" => {
                    let m: String = v
                        .get("m")
                        .and_then(|m| m.as_str())
                        .unwrap_or("")
                        .chars()
                        .take(40)
                        .collect();
                    let c = &d.ciz;
                    if c.cizen.is_none() || c.cizen.as_deref() == Some(&kim) || c.bilenler.contains(&kim) || m.trim().is_empty() {
                        return;
                    }
                    let ad = d.ad(&kim);
                    if sade(&m) == sade(&d.ciz.kelime) {
                        let cizen = d.ciz.cizen.clone().unwrap_or_default();
                        let c = &mut d.ciz;
                        c.bilenler.insert(kim.clone());
                        *c.puan.entry(kim.clone()).or_default() += 2;
                        *c.puan.entry(cizen.clone()).or_default() += 1;
                        c.tahminler.push((ad.clone(), "✅ bildi!".into()));
                        // Çizen dışında herkes bildiyse tur biter.
                        let mut oyuncular: HashSet<String> =
                            d.kanallar.values().map(|k| k.kimlik.clone()).collect();
                        oyuncular.insert(HOST.into());
                        oyuncular.remove(&cizen);
                        if oyuncular.iter().all(|o| d.ciz.bilenler.contains(o)) {
                            d.tur_bitir("Herkes bildi!");
                        }
                    } else {
                        d.ciz.tahminler.push((ad, m));
                    }
                    let n = d.ciz.tahminler.len();
                    if n > 8 {
                        d.ciz.tahminler.drain(..n - 8);
                    }
                }
                "bitir" => {
                    if d.ciz.cizen.as_deref() != Some(&kim) && conn != 0 {
                        return;
                    }
                    d.tur_bitir("Tur bitti.");
                }
                "durum" => {}
                _ => return,
            }
            d.oyun_yay();
        }
        // CM paneli açılınca güncel durumu ister.
        "durum" => {
            d.sure_denetle();
            let v = d.oyun_json(HOST);
            d.cm_e(&v);
            // Paneldeki tahta (Mac'te tek çizim yeri): tüm çizgiler + ekran oranı.
            let hepsi: Vec<Value> = d.cizgiler.iter().map(Durum::cizgi_json).collect();
            let (w, h) = ekran_boyu();
            d.cm_e(&json!({ "t": "hepsi", "c": hepsi, "w": w, "h": h }));
        }
        // Paylaşan oyun açtı: izleyicilere çağrı.
        "davet" if conn == 0 => {
            let oyun = v.get("oyun").and_then(|o| o.as_str()).unwrap_or("");
            if matches!(oyun, "xox" | "tkm" | "ciz") {
                d.izleyicilere(&json!({ "t": "davet", "oyun": oyun }));
            }
        }
        // Paylaşanın kalemi (CM paneli ya da katman, Esc ile kapatınca): katmana ve panele.
        "hkalem" if conn == 0 => {
            let acik = v.get("acik").and_then(|x| x.as_bool()).unwrap_or(false);
            let k = json!({
                "t": "kalem",
                "acik": acik,
                "r": sayi("r").unwrap_or(0).min(5),
                "k": sayi("k").unwrap_or(1).min(2),
                "silgi": v.get("silgi").and_then(|x| x.as_bool()).unwrap_or(false),
            });
            katman::kalem(&k);
            // Katmandan (sağ tık) kapanınca panel de görsün.
            if let Some(kn) = d.kanallar.values().next() {
                let p = json!({ "t": "hkalem", "acik": acik });
                kn.cm.send(ipc::Data::ChatMessage { text: metin(&p) }).ok();
            }
        }
        // Katman süreci açıldı: elindeki her şeyi ver.
        "katman_hazir" if conn == 0 => {
            let hepsi: Vec<Value> = d.cizgiler.iter().map(Durum::cizgi_json).collect();
            katman::hazir(json!({ "t": "hepsi", "c": hepsi }));
        }
        _ => {}
    }
}

fn ekran_boyu() -> (i64, i64) {
    if let Ok(ds) = crate::server::display_service::try_get_displays() {
        if let Some(e) = ds.iter().find(|e| e.is_primary()).or(ds.first()) {
            return (e.width() as i64, e.height() as i64);
        }
    }
    (16, 9)
}

/// Paylaşanın gerçek ekranındaki çizim katmanı (src/whiteboard, ayrı kullanıcı süreci). Windows ve Mac.
mod katman {
    #[cfg(any(windows, target_os = "macos"))]
    use serde_json::json;
    use serde_json::Value;
    #[cfg(any(windows, target_os = "macos"))]
    use std::sync::Mutex;

    #[cfg(any(windows, target_os = "macos"))]
    const ANAHTAR: &str = "uz";

    #[cfg(any(windows, target_os = "macos"))]
    lazy_static::lazy_static! {
        // (açıldı mı, bağlandı mı, paylaşanın son kalem ayarı). Bağlanana kadar olay yollanmaz:
        // whiteboard açılırken TX kilidini tutar, beklemek izle bağlantılarını durdururdu.
        static ref KATMAN: Mutex<(bool, bool, Value)> = Mutex::new((false, false, Value::Null));
    }

    #[cfg(any(windows, target_os = "macos"))]
    fn yolla(v: &Value) {
        crate::whiteboard::update_whiteboard(
            ANAHTAR.to_owned(),
            crate::whiteboard::CustomEvent::Uz(v.to_string()),
        );
    }

    #[cfg(any(windows, target_os = "macos"))]
    fn ac() {
        let mut k = KATMAN.lock().unwrap();
        if !k.0 {
            k.0 = true;
            crate::whiteboard::register_whiteboard(ANAHTAR.to_owned());
        }
    }

    /// Çizgi olayları (c/s/temizle) katmana da gider; ilk çizgide katman açılır.
    pub fn cizim(v: &Value) {
        #[cfg(any(windows, target_os = "macos"))]
        {
            let t = v.get("t").and_then(|t| t.as_str()).unwrap_or("");
            if !matches!(t, "c" | "s" | "temizle") {
                return;
            }
            if t == "c" {
                ac();
            }
            if KATMAN.lock().unwrap().1 {
                yolla(v);
            }
        }
        #[cfg(not(any(windows, target_os = "macos")))]
        let _ = v;
    }

    pub fn kalem(v: &Value) {
        #[cfg(any(windows, target_os = "macos"))]
        {
            if v.get("acik").and_then(|x| x.as_bool()).unwrap_or(false) {
                ac();
            }
            let mut k = KATMAN.lock().unwrap();
            k.2 = v.clone();
            if k.1 {
                yolla(v);
            }
        }
        #[cfg(not(any(windows, target_os = "macos")))]
        let _ = v;
    }

    pub fn hazir(hepsi: Value) {
        #[cfg(any(windows, target_os = "macos"))]
        {
            let k = {
                let mut k = KATMAN.lock().unwrap();
                if !k.0 {
                    return;
                }
                k.1 = true;
                k.2.clone()
            };
            yolla(&hepsi);
            yolla(&alan());
            if !k.is_null() {
                yolla(&k);
            }
        }
        #[cfg(not(any(windows, target_os = "macos")))]
        let _ = hepsi;
    }

    /// Paylaşılan alan: tek pencere paylaşımında pencere (katman kendisi izler), yoksa ana ekran.
    #[cfg(any(windows, target_os = "macos"))]
    fn alan() -> Value {
        let pencere = super::super::uzak_pencere::secili().unwrap_or(0);
        let (mut x, mut y, mut w, mut h) = (0, 0, 0, 0);
        if let Ok(ds) = crate::server::display_service::try_get_displays() {
            if let Some(e) = ds.iter().find(|e| e.is_primary()).or(ds.first()) {
                (x, y) = (e.origin().0, e.origin().1);
                (w, h) = (e.width() as i32, e.height() as i32);
            }
        }
        json!({ "t": "alan", "hwnd": pencere, "x": x, "y": y, "w": w, "h": h })
    }

    /// Paylaşım kaynağı değişince (izleyici yeniden bağlanır) çizgiler doğru yere otursun.
    pub fn alan_yenile() {
        #[cfg(any(windows, target_os = "macos"))]
        if KATMAN.lock().unwrap().1 {
            yolla(&alan());
        }
    }

    /// Son izleyici gidince katman kapanır.
    pub fn kapat() {
        #[cfg(any(windows, target_os = "macos"))]
        {
            let mut k = KATMAN.lock().unwrap();
            if k.0 {
                k.0 = false;
                k.1 = false;
                k.2 = Value::Null;
                crate::whiteboard::unregister_whiteboard(ANAHTAR.to_owned());
            }
        }
    }

}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn kurallar() {
        assert_eq!(sade(" Kardan Adam "), "kardanadam");
        assert_eq!(sade("IŞIK"), sade("ışık"));
        assert_eq!(sade("İNCİR"), "incir");
        assert_eq!(tkm_sonuc(0, 2), 1); // taş makası yener
        assert_eq!(tkm_sonuc(0, 1), 2); // kağıt taşı yener
        assert_eq!(tkm_sonuc(2, 1), 1); // makas kağıdı yener
        assert_eq!(tkm_sonuc(1, 1), 0);
        assert_eq!(xox_hat(&[1, 1, 1, 0, 0, 0, 0, 0, 0]), Some([0, 1, 2]));
        assert_eq!(xox_hat(&[1, 2, 1, 0, 0, 0, 0, 0, 0]), None);
    }
}
