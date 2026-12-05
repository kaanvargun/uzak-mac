//! Uzak izle kalemi, Mac: uz_katman.rs'in eşi (piet/CoreGraphics ile çizer).
//! Koordinatlar paylaşılan alana göre 0..1000. Katman pencereleri mantıksal (point) birimde çalışır.
use piet::{
    kurbo::{BezPath, Rect},
    Color, FontFamily, LineCap, LineJoin, RenderContext, StrokeStyle, Text, TextLayoutBuilder,
};
use piet_coregraphics::CoreGraphicsContext;
use serde_json::{json, Value};
use std::time::Instant;

const RENK: [(u8, u8, u8); 6] = [
    (0xef, 0x47, 0x6f),
    (0xff, 0xd1, 0x66),
    (0x06, 0xd6, 0xa0),
    (0x11, 0x8a, 0xb2),
    (0x9b, 0x5d, 0xe5),
    (0x2b, 0x26, 0x22),
];
const KAL: [f64; 3] = [3.0, 7.0, 13.0];
const PARCA: usize = 70;

struct Cizgi {
    g: u64,
    o: i64,
    i: u64,
    r: usize,
    k: usize,
    n: Vec<u16>,
}

#[derive(Default)]
pub(super) struct UzMac {
    cizgiler: Vec<Cizgi>,
    pencere: u32,
    /// Paylaşılan pencerenin son sınırları (global, point).
    pencere_kutu: Option<(f64, f64, f64, f64)>,
    son_kutu_t: Option<Instant>,
    kalem: Option<(usize, usize, bool)>,
    basili: bool,
    yerel: Vec<u16>,
    yerel_i: u64,
    bekleyen: Vec<u16>,
    son_gonder: Option<Instant>,
    /// Son çizimden beri ekranda bir şey değişti mi (macos.rs yeniden çizimi buna göre seyreltir).
    pub(super) kirli: bool,
}

fn gonder(v: Value) {
    if let Some(tx) = super::server::UZ_GERI.lock().unwrap().as_ref() {
        tx.send(v.to_string()).ok();
    }
}

fn sayi(v: &Value, a: &str) -> u64 {
    v.get(a).and_then(|x| x.as_u64()).unwrap_or(0)
}

fn noktalar(v: &Value) -> Vec<u16> {
    v.get("n")
        .and_then(|n| n.as_array())
        .map(|a| a.iter().filter_map(|x| x.as_u64()).map(|x| x.min(1000) as u16).collect())
        .unwrap_or_default()
}

fn cizgi(v: &Value) -> Cizgi {
    Cizgi {
        g: sayi(v, "g"),
        o: v.get("o").and_then(|x| x.as_i64()).unwrap_or(-1),
        i: sayi(v, "i"),
        r: (sayi(v, "r") as usize).min(5),
        k: (sayi(v, "k") as usize).min(2),
        n: noktalar(v),
    }
}

impl UzMac {
    /// Gelen olay; Some(açık): kalem açıldı/kapandı.
    pub fn olay(&mut self, j: &str) -> Option<bool> {
        self.kirli = true;
        let Ok(v) = serde_json::from_str::<Value>(j) else {
            return None;
        };
        let mut sonuc = None;
        match v.get("t").and_then(|t| t.as_str()).unwrap_or("") {
            "c" => {
                let g = sayi(&v, "g");
                if v.get("o").and_then(|x| x.as_i64()) == Some(0) {
                    self.yerel_i = self.yerel_i.max(sayi(&v, "i"));
                }
                if let Some(c) = self.cizgiler.iter_mut().find(|c| c.g == g) {
                    c.n.extend(noktalar(&v));
                } else {
                    self.cizgiler.push(cizgi(&v));
                }
            }
            "s" => {
                let gs: Vec<u64> = v
                    .get("g")
                    .and_then(|g| g.as_array())
                    .map(|a| a.iter().filter_map(|x| x.as_u64()).collect())
                    .unwrap_or_default();
                self.cizgiler.retain(|c| !gs.contains(&c.g));
            }
            "temizle" => self.cizgiler.clear(),
            "hepsi" => {
                self.cizgiler = v
                    .get("c")
                    .and_then(|c| c.as_array())
                    .map(|a| a.iter().map(cizgi).collect())
                    .unwrap_or_default();
                if let Some(c) = self.cizgiler.iter().filter(|c| c.o == 0).map(|c| c.i).max() {
                    self.yerel_i = self.yerel_i.max(c);
                }
            }
            "alan" => {
                self.pencere = v.get("hwnd").and_then(|x| x.as_u64()).unwrap_or(0) as u32;
                self.pencere_kutu = None;
                self.son_kutu_t = None;
            }
            "kalem" => {
                let acik = v.get("acik").and_then(|x| x.as_bool()).unwrap_or(false);
                let onceki = self.kalem.is_some();
                self.kalem = acik.then(|| {
                    (
                        (sayi(&v, "r") as usize).min(5),
                        (sayi(&v, "k") as usize).min(2),
                        v.get("silgi").and_then(|x| x.as_bool()).unwrap_or(false),
                    )
                });
                if !acik {
                    self.birak();
                }
                if onceki != acik {
                    sonuc = Some(acik);
                }
            }
            _ => {}
        }
        sonuc
    }

    /// Paylaşılan alan, verilen katman penceresinin (origin, boy: global point) içinde.
    fn alan(&mut self, origin: (f64, f64), boy: (f64, f64)) -> Option<(f64, f64, f64, f64)> {
        if self.pencere != 0 {
            if self.son_kutu_t.map_or(true, |t| t.elapsed().as_millis() >= 100) {
                self.son_kutu_t = Some(Instant::now());
                self.pencere_kutu = pencere_alani(self.pencere);
            }
            let (x, y, w, h) = self.pencere_kutu?;
            // Pencere, ortası hangi ekrandaysa onun katmanında çizilir.
            let (mx, my) = (x + w / 2.0, y + h / 2.0);
            if mx < origin.0 || my < origin.1 || mx >= origin.0 + boy.0 || my >= origin.1 + boy.1 {
                return None;
            }
            return Some((x - origin.0, y - origin.1, w, h));
        }
        // Tüm ekran paylaşımı: ana ekran (global koordinatı 0,0).
        if origin.0.abs() < 0.5 && origin.1.abs() < 0.5 && boy.0 > 0.0 && boy.1 > 0.0 {
            return Some((0.0, 0.0, boy.0, boy.1));
        }
        None
    }

    fn nokta(&mut self, x: f64, y: f64, origin: (f64, f64), boy: (f64, f64)) -> Option<(u16, u16)> {
        let (ax, ay, aw, ah) = self.alan(origin, boy)?;
        let (fx, fy) = (x - ax, y - ay);
        if fx < 0.0 || fy < 0.0 || fx > aw || fy > ah {
            return None;
        }
        let nx = (fx / aw * 1000.0).round().clamp(0.0, 1000.0) as u16;
        let ny = (fy / ah * 1000.0).round().clamp(0.0, 1000.0) as u16;
        Some((nx, ny))
    }

    /// x, y: katman penceresinde mantıksal konum.
    pub fn fare(&mut self, x: f64, y: f64, origin: (f64, f64), boy: (f64, f64)) {
        self.kirli |= self.basili;
        if !self.basili || self.kalem.is_none() {
            return;
        }
        let Some((nx, ny)) = self.nokta(x, y, origin, boy) else {
            return;
        };
        if self.yerel.len() >= 2 && self.yerel[self.yerel.len() - 2..] == [nx, ny] {
            return;
        }
        self.yerel.extend([nx, ny]);
        self.bekleyen.extend([nx, ny]);
        self.gonder_bekleyen(false);
    }

    pub fn tus(&mut self, sol: bool, basildi: bool, x: f64, y: f64, origin: (f64, f64), boy: (f64, f64)) {
        self.kirli = true;
        let Some((r, k, silgi)) = self.kalem else {
            return;
        };
        if !sol {
            // Sağ tık: kalemi kapat (panele de bildirilir).
            if basildi {
                gonder(json!({ "t": "hkalem", "acik": false, "r": r, "k": k, "silgi": silgi }));
            }
            return;
        }
        if basildi {
            self.basili = true;
            self.yerel_i += 1;
            self.yerel.clear();
            self.bekleyen.clear();
            self.fare(x, y, origin, boy);
        } else {
            self.birak();
        }
    }

    fn birak(&mut self) {
        if self.basili {
            self.gonder_bekleyen(true);
        }
        self.basili = false;
        self.yerel.clear();
    }

    /// Noktalar ~50 ms'de bir toplu gider (web ile aynı).
    pub fn gonder_bekleyen(&mut self, hemen: bool) {
        let Some((r, k, silgi)) = self.kalem else {
            return;
        };
        if self.bekleyen.is_empty() {
            return;
        }
        if !hemen && self.son_gonder.is_some_and(|t| t.elapsed().as_millis() < 50) {
            return;
        }
        self.son_gonder = Some(Instant::now());
        let hepsi = std::mem::take(&mut self.bekleyen);
        for p in hepsi.chunks(PARCA) {
            if silgi {
                gonder(json!({ "t": "sil", "rr": 10 + KAL[k] as u64 * 2, "n": p }));
            } else {
                gonder(json!({ "t": "c", "i": self.yerel_i, "r": r, "k": k, "n": p }));
            }
        }
    }

    /// Ekranda çizilecek bir şey var mı (paylaşılan pencere kayabileceği için ara ara yeniden çizilir).
    pub(super) fn dolu(&self) -> bool {
        !self.cizgiler.is_empty() || !self.yerel.is_empty() || self.kalem.is_some()
    }

    pub fn ciz(&mut self, ctx: &mut CoreGraphicsContext, origin: (f64, f64), boy: (f64, f64)) {
        let Some((ax, ay, aw, ah)) = self.alan(origin, boy) else {
            return;
        };
        let stil = StrokeStyle::new().line_cap(LineCap::Round).line_join(LineJoin::Round);
        let cek = |ctx: &mut CoreGraphicsContext, r: usize, k: usize, n: &[u16]| {
            if n.len() < 2 {
                return;
            }
            let px = |j: usize| (ax + n[j] as f64 * aw / 1000.0, ay + n[j + 1] as f64 * ah / 1000.0);
            let mut yol = BezPath::new();
            let (x0, y0) = px(0);
            yol.move_to((x0, y0));
            if n.len() == 2 {
                yol.line_to((x0 + 0.1, y0));
            }
            for j in (2..n.len() - 1).step_by(2) {
                yol.line_to(px(j));
            }
            let (cr, cg, cb) = RENK[r];
            let w = (KAL[k] * aw / 900.0).max(1.5);
            ctx.stroke_styled(yol, &Color::rgba8(cr, cg, cb, 255), w, &stil);
        };
        for c in &self.cizgiler {
            // Paylaşanın şu an çizdiği çizgi yerelden çizilir.
            if self.basili && c.o == 0 && c.i == self.yerel_i {
                continue;
            }
            cek(ctx, c.r, c.k, &c.n);
        }
        if let Some((r, k, silgi)) = self.kalem {
            if !silgi {
                let yerel = self.yerel.clone();
                cek(ctx, r, k, &yerel);
            }
            // Kalem açık: alanın çerçevesi + kısa ipucu.
            let sari = Color::rgba8(0xff, 0xd1, 0x66, 230);
            ctx.stroke(Rect::new(ax + 2.0, ay + 2.0, ax + aw - 2.0, ay + ah - 2.0), &sari, 4.0);
            let yazi = if silgi { "Silgi açık  ·  sağ tık: kapat" } else { "Kalem açık  ·  sağ tık: kapat" };
            let kutu = Rect::new(ax + aw / 2.0 - 140.0, ay + 14.0, ax + aw / 2.0 + 140.0, ay + 46.0);
            ctx.fill(kutu.to_rounded_rect(8.0), &Color::rgba8(0xff, 0xf7, 0xe3, 240));
            ctx.stroke(kutu.to_rounded_rect(8.0), &Color::rgba8(0x2b, 0x26, 0x22, 255), 2.5);
            let duzen = ctx
                .text()
                .new_text_layout(yazi.to_string())
                .font(FontFamily::SYSTEM_UI, 16.0)
                .text_color(Color::rgba8(0x2b, 0x26, 0x22, 255))
                .build();
            if let Ok(duzen) = duzen {
                ctx.draw_text(&duzen, (kutu.x0 + 18.0, kutu.y0 + 7.0));
            }
        }
    }
}

/// Paylaşılan pencerenin global sınırları (point, sol üst köşe başlangıç).
fn pencere_alani(no: u32) -> Option<(f64, f64, f64, f64)> {
    use core_graphics::{
        display::{CFArrayGetCount, CFArrayGetValueAtIndex, CFRelease, CGWindowListCopyWindowInfo},
        geometry::{CGPoint, CGRect, CGSize},
        window::kCGWindowBounds,
    };
    use objc::{msg_send, runtime::Object, sel, sel_impl};
    #[link(name = "CoreGraphics", kind = "framework")]
    extern "C" {
        fn CGRectMakeWithDictionaryRepresentation(dict: *const std::ffi::c_void, rect: *mut CGRect) -> bool;
    }
    const PENCERE_DAHIL: u32 = 1 << 3; // kCGWindowListOptionIncludingWindow
    unsafe {
        let dizi = CGWindowListCopyWindowInfo(PENCERE_DAHIL, no);
        if dizi.is_null() {
            return None;
        }
        let mut sonuc = None;
        if CFArrayGetCount(dizi) > 0 {
            let w = CFArrayGetValueAtIndex(dizi, 0) as *mut Object;
            let d: *mut Object = msg_send![w, valueForKey: kCGWindowBounds as *mut Object];
            let mut r = CGRect::new(&CGPoint::new(0.0, 0.0), &CGSize::new(0.0, 0.0));
            if !d.is_null() && CGRectMakeWithDictionaryRepresentation(d as _, &mut r) {
                if r.size.width > 0.0 && r.size.height > 0.0 {
                    sonuc = Some((r.origin.x, r.origin.y, r.size.width, r.size.height));
                }
            }
        }
        CFRelease(dizi as _);
        sonuc
    }
}
