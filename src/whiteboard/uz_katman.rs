//! Uzak izle kalemi: paylaşanın gerçek ekranında herkesin çizgileri + paylaşanın kendi kalemi.
//! Olaylar src/server/uzak_oyun.rs'ten CustomEvent::Uz(JSON) olarak gelir; paylaşanın çizdikleri
//! server::UZ_GERI ile geri gider. Koordinatlar paylaşılan alana göre 0..1000 (web oyun.js ile aynı).
use super::win_linux::draw_text;
use serde_json::{json, Value};
use std::time::Instant;
use tao::window::Window;
use tiny_skia::{FillRule, LineCap, LineJoin, Paint, PathBuilder, PixmapMut, Rect, Stroke, Transform};
use ttf_parser::Face;

const RENK: [(u8, u8, u8); 6] = [
    (0xef, 0x47, 0x6f),
    (0xff, 0xd1, 0x66),
    (0x06, 0xd6, 0xa0),
    (0x11, 0x8a, 0xb2),
    (0x9b, 0x5d, 0xe5),
    (0x2b, 0x26, 0x22),
];
const KAL: [f32; 3] = [3.0, 7.0, 13.0];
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
pub(super) struct UzKatman {
    cizgiler: Vec<Cizgi>,
    hwnd: isize,
    ekran: (i32, i32, i32, i32),
    kalem: Option<(usize, usize, bool)>,
    basili: bool,
    yerel: Vec<u16>,
    yerel_i: u64,
    bekleyen: Vec<u16>,
    son_gonder: Option<Instant>,
    gizli: bool,
    son_alan: Option<(f32, f32, f32, f32)>,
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

impl UzKatman {
    pub fn aktif(&self) -> bool {
        !self.cizgiler.is_empty() || self.kalem.is_some()
    }

    /// Tek pencere paylaşımında pencerenin yeri değişebilir; katman bunu kendisi izler.
    pub fn pencere_var(&self) -> bool {
        self.hwnd != 0
    }

    /// Gelen olay; true: yeniden çizilmeli.
    pub fn olay(&mut self, j: &str, window: &Window) -> bool {
        let Ok(v) = serde_json::from_str::<Value>(j) else {
            return false;
        };
        if !self.gizli {
            self.gizli = true;
            yakalamadan_gizle(window);
        }
        match v.get("t").and_then(|t| t.as_str()).unwrap_or("") {
            "c" => {
                let (g, n) = (sayi(&v, "g"), noktalar(&v));
                // Paneldeki tahta da paylaşan (0) adına çizer: numaralar çakışmasın.
                if v.get("o").and_then(|x| x.as_i64()) == Some(0) {
                    self.yerel_i = self.yerel_i.max(sayi(&v, "i"));
                }
                if let Some(c) = self.cizgiler.iter_mut().find(|c| c.g == g) {
                    c.n.extend(n);
                } else {
                    self.cizgiler.push(Cizgi {
                        g,
                        o: v.get("o").and_then(|x| x.as_i64()).unwrap_or(-1),
                        i: sayi(&v, "i"),
                        r: (sayi(&v, "r") as usize).min(5),
                        k: (sayi(&v, "k") as usize).min(2),
                        n,
                    });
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
                self.cizgiler.clear();
                if let Some(a) = v.get("c").and_then(|c| c.as_array()) {
                    for c in a {
                        self.cizgiler.push(Cizgi {
                            g: sayi(c, "g"),
                            o: c.get("o").and_then(|x| x.as_i64()).unwrap_or(-1),
                            i: sayi(c, "i"),
                            r: (sayi(c, "r") as usize).min(5),
                            k: (sayi(c, "k") as usize).min(2),
                            n: noktalar(c),
                        });
                    }
                }
                if let Some(c) = self.cizgiler.iter().filter(|c| c.o == 0).map(|c| c.i).max() {
                    self.yerel_i = self.yerel_i.max(c);
                }
            }
            "alan" => {
                self.hwnd = v.get("hwnd").and_then(|x| x.as_i64()).unwrap_or(0) as isize;
                let s = |a: &str| v.get(a).and_then(|x| x.as_i64()).unwrap_or(0) as i32;
                self.ekran = (s("x"), s("y"), s("w"), s("h"));
            }
            "kalem" => {
                let acik = v.get("acik").and_then(|x| x.as_bool()).unwrap_or(false);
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
                window.set_ignore_cursor_events(!acik).ok();
                if acik {
                    tiklayinca_one_gelme(window);
                }
            }
            _ => return false,
        }
        true
    }

    /// Paylaşılan alan, katman penceresinin koordinatlarında.
    pub fn alan(&mut self, window: &Window) -> Option<(f32, f32, f32, f32)> {
        let (mut x, mut y, mut w, mut h) = self.ekran;
        if self.hwnd != 0 {
            (x, y, w, h) = pencere_alani(self.hwnd)?;
        }
        if w <= 0 || h <= 0 {
            return None;
        }
        let p = window.inner_position().ok()?;
        let a = ((x - p.x) as f32, (y - p.y) as f32, w as f32, h as f32);
        self.son_alan = Some(a);
        Some(a)
    }

    fn nokta(&self, x: f64, y: f64) -> Option<(u16, u16)> {
        let (ax, ay, aw, ah) = self.son_alan?;
        let (fx, fy) = (x as f32 - ax, y as f32 - ay);
        if fx < 0.0 || fy < 0.0 || fx > aw || fy > ah {
            return None;
        }
        let nx = ((x as f32 - ax) / aw * 1000.0).round().clamp(0.0, 1000.0) as u16;
        let ny = ((y as f32 - ay) / ah * 1000.0).round().clamp(0.0, 1000.0) as u16;
        Some((nx, ny))
    }

    pub fn fare(&mut self, x: f64, y: f64) -> bool {
        if !self.basili || self.kalem.is_none() {
            return false;
        }
        let Some((nx, ny)) = self.nokta(x, y) else {
            return false;
        };
        if self.yerel.len() >= 2 && self.yerel[self.yerel.len() - 2..] == [nx, ny] {
            return false;
        }
        self.yerel.extend([nx, ny]);
        self.bekleyen.extend([nx, ny]);
        self.gonder_bekleyen(false);
        true
    }

    pub fn tus(&mut self, sol: bool, basildi: bool, x: f64, y: f64) -> bool {
        let Some((r, k, silgi)) = self.kalem else {
            return false;
        };
        if !sol {
            // Sağ tık: kalemi kapat (panele de bildirilir).
            if basildi {
                gonder(json!({ "t": "hkalem", "acik": false, "r": r, "k": k, "silgi": silgi }));
            }
            return false;
        }
        if basildi {
            self.basili = true;
            self.yerel_i += 1;
            self.yerel.clear();
            self.bekleyen.clear();
            self.fare(x, y);
        } else {
            self.birak();
        }
        true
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

    pub fn ciz(&mut self, pixmap: &mut PixmapMut, window: &Window, face: Option<&Face>) {
        let Some((ax, ay, aw, ah)) = self.alan(window) else {
            return;
        };
        let cek = |pixmap: &mut PixmapMut, r: usize, k: usize, n: &[u16]| {
            if n.len() < 2 {
                return;
            }
            let mut pb = PathBuilder::new();
            let px = |j: usize| (ax + n[j] as f32 * aw / 1000.0, ay + n[j + 1] as f32 * ah / 1000.0);
            let (x0, y0) = px(0);
            pb.move_to(x0, y0);
            if n.len() == 2 {
                pb.line_to(x0 + 0.1, y0);
            }
            for j in (2..n.len() - 1).step_by(2) {
                let (x, y) = px(j);
                pb.line_to(x, y);
            }
            let Some(path) = pb.finish() else {
                return;
            };
            let (cr, cg, cb) = RENK[r];
            let mut paint = Paint::default();
            // Tampon BGRA.
            paint.set_color_rgba8(cb, cg, cr, 255);
            paint.anti_alias = true;
            let mut st = Stroke::default();
            st.width = (KAL[k] * aw / 900.0).max(1.5);
            st.line_cap = LineCap::Round;
            st.line_join = LineJoin::Round;
            pixmap.stroke_path(&path, &paint, &st, Transform::identity(), None);
        };
        for c in &self.cizgiler {
            // Paylaşanın şu an çizdiği çizgi yerelden çizilir.
            if self.basili && c.o == 0 && c.i == self.yerel_i {
                continue;
            }
            cek(pixmap, c.r, c.k, &c.n);
        }
        if let Some((r, k, silgi)) = self.kalem {
            if !silgi {
                cek(pixmap, r, k, &self.yerel);
            }
            // Kalem açık: alanın çerçevesi + kısa ipucu.
            let mut sari = Paint::default();
            sari.set_color_rgba8(0x66, 0xd1, 0xff, 230);
            let mut st = Stroke::default();
            st.width = 4.0;
            if let Some(rect) = Rect::from_xywh(ax + 2.0, ay + 2.0, aw - 4.0, ah - 4.0) {
                pixmap.stroke_path(&PathBuilder::from_rect(rect), &sari, &st, Transform::identity(), None);
            }
            if let Some(face) = face {
                let yazi = if silgi { "Silgi açık  ·  sağ tık: kapat" } else { "Kalem açık  ·  sağ tık: kapat" };
                let (bx, by) = (ax + aw / 2.0 - 150.0, ay + 14.0);
                if let Some(rect) = Rect::from_xywh(bx, by, 300.0, 34.0) {
                    let mut zemin = Paint::default();
                    zemin.set_color_rgba8(0xe3, 0xf7, 0xff, 240);
                    pixmap.fill_path(&PathBuilder::from_rect(rect), &zemin, FillRule::Winding, Transform::identity(), None);
                    let mut murekkep = Paint::default();
                    murekkep.set_color_rgba8(0x22, 0x26, 0x2b, 255);
                    murekkep.anti_alias = true;
                    pixmap.stroke_path(&PathBuilder::from_rect(rect), &murekkep, &Stroke { width: 2.5, ..Default::default() }, Transform::identity(), None);
                    draw_text(pixmap, face, yazi, bx + 16.0, by + 24.0, &murekkep, 17.0);
                }
            }
        }
    }
}

fn pencere_alani(h: isize) -> Option<(i32, i32, i32, i32)> {
    use winapi::{
        shared::windef::{HWND, POINT, RECT},
        um::winuser::{ClientToScreen, GetClientRect, IsIconic, IsWindow},
    };
    unsafe {
        let h = h as HWND;
        if IsWindow(h) == 0 || IsIconic(h) != 0 {
            return None;
        }
        let mut r: RECT = std::mem::zeroed();
        if GetClientRect(h, &mut r) == 0 {
            return None;
        }
        let mut p = POINT { x: 0, y: 0 };
        if ClientToScreen(h, &mut p) == 0 {
            return None;
        }
        Some((p.x, p.y, r.right - r.left, r.bottom - r.top))
    }
}

/// Çizimler izleyicilere zaten kendi ekranlarında çiziliyor; video'ya ikinci kez girmesin.
fn yakalamadan_gizle(window: &Window) {
    use tao::platform::windows::WindowExtWindows;
    unsafe {
        winapi::um::winuser::SetWindowDisplayAffinity(window.hwnd() as _, 0x11);
    }
}

/// Kalem açıkken katmana tıklamak onu öne getirmesin: paylaşanın paneli (CM) üstte kalsın.
fn tiklayinca_one_gelme(window: &Window) {
    use tao::platform::windows::WindowExtWindows;
    use winapi::um::winuser::{GetWindowLongW, SetWindowLongW, GWL_EXSTYLE, WS_EX_NOACTIVATE};
    unsafe {
        let h = window.hwnd() as _;
        let s = GetWindowLongW(h, GWL_EXSTYLE);
        SetWindowLongW(h, GWL_EXSTYLE, s | WS_EX_NOACTIVATE as i32);
    }
}
