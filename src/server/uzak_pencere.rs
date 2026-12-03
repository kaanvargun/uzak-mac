//! Uzak: "Ekranımı paylaş"ta tek uygulama penceresi. Ayar `uzak-izle-pencere` = pencerenin HWND'si
//! (boşsa tüm ekran). İzleyiciler ayrı bir video servisine (VideoSource::Pencere) bağlanır; sahibin
//! kendi uzak oturumu monitör servisinde kalır. Pencere PrintWindow(PW_RENDERFULLCONTENT) ile alınır:
//! üstüne başka pencere gelse de yalnız o pencere görünür. Pencere kapanır ya da küçülürse siyah kare
//! gider, asla tüm ekrana düşülmez.
use base::message_proto::DisplayInfo;
#[cfg_attr(not(windows), allow(unused_imports))]
use hbb_common::{config::Config, log, ResultType};
use std::sync::Mutex;

pub const AYAR: &str = "uzak-izle-pencere";

lazy_static::lazy_static! {
    static ref BOYUT: Mutex<(usize, usize)> = Mutex::new((1280, 720));
}

/// İzleyiciye bildirilen "ekran": paylaşılan pencerenin son yakalama boyutu.
pub fn ekran_bilgisi() -> DisplayInfo {
    let (g, y) = *BOYUT.lock().unwrap();
    DisplayInfo {
        width: g as _,
        height: y as _,
        name: "Pencere".to_owned(),
        online: true,
        cursor_embedded: true,
        scale: 1.0,
        ..Default::default()
    }
}

/// Paylaşılan pencere (yoksa tüm ekran paylaşılıyor).
pub fn secili() -> Option<isize> {
    Config::get_option(AYAR).parse::<isize>().ok().filter(|h| *h != 0)
}

pub fn aktif() -> bool {
    secili().is_some()
}

/// Arayüzdeki seçim listesi: görünür, başlıklı, araç penceresi olmayan üst pencereler.
/// JSON: [{"h": hwnd, "ad": başlık, "uyg": exe adı}]
pub fn liste_json() -> String {
    #[cfg(windows)]
    let liste: Vec<_> = win::pencereler()
        .into_iter()
        .map(|(h, ad, uyg)| serde_json::json!({ "h": h.to_string(), "ad": ad, "uyg": uyg }))
        .collect();
    #[cfg(not(windows))]
    let liste: Vec<serde_json::Value> = Vec::new();
    serde_json::Value::Array(liste).to_string()
}

#[cfg(windows)]
pub fn yakalayici() -> ResultType<(Box<dyn scrap::TraitCapturer>, usize, usize)> {
    let Some(h) = secili() else {
        hbb_common::bail!("paylasilan pencere yok");
    };
    let c = win::Yakalayici::yeni(h)?;
    let (g, y) = (c.genislik, c.yukseklik);
    *BOYUT.lock().unwrap() = (g, y);
    log::info!("uzak pencere: {h:#x} yakalaniyor {g}x{y}");
    Ok((Box::new(c), g, y))
}

#[cfg(windows)]
mod win {
    use super::secili;
    use hbb_common::{bail, ResultType};
    use scrap::{Frame, PixelBuffer, TraitCapturer};
    use std::{io, mem, ptr, time::Instant};
    use winapi::{
        shared::{minwindef::*, windef::*},
        um::{wingdi::*, winuser::*},
    };

    pub fn pencereler() -> Vec<(isize, String, String)> {
        unsafe extern "system" fn topla(h: HWND, l: LPARAM) -> BOOL {
            let liste = &mut *(l as *mut Vec<(isize, String, String)>);
            if IsWindowVisible(h) == 0 || !GetWindow(h, GW_OWNER).is_null() {
                return TRUE;
            }
            let stil = GetWindowLongW(h, GWL_EXSTYLE) as u32;
            if stil & WS_EX_TOOLWINDOW != 0 {
                return TRUE;
            }
            let mut b = [0u16; 512];
            let n = GetWindowTextW(h, b.as_mut_ptr(), b.len() as i32);
            if n <= 0 {
                return TRUE;
            }
            let ad = String::from_utf16_lossy(&b[..n as usize]);
            if ad == "Program Manager" {
                return TRUE;
            }
            let mut pid = 0u32;
            GetWindowThreadProcessId(h, &mut pid);
            let uyg = crate::platform::windows::get_process_executable_path(pid)
                .ok()
                .and_then(|p| p.file_stem().map(|s| s.to_string_lossy().into_owned()))
                .unwrap_or_default();
            liste.push((h as isize, ad, uyg));
            TRUE
        }
        let mut liste = Vec::new();
        unsafe { EnumWindows(Some(topla), &mut liste as *mut _ as LPARAM) };
        liste
    }

    fn istemci_boyutu(h: HWND) -> Option<(usize, usize)> {
        let mut r: RECT = unsafe { mem::zeroed() };
        if unsafe { GetClientRect(h, &mut r) } == 0 {
            return None;
        }
        // Kodlayıcılar çift boyut ister.
        let g = ((r.right - r.left).max(2) as usize) & !1;
        let y = ((r.bottom - r.top).max(2) as usize) & !1;
        Some((g, y))
    }

    pub struct Yakalayici {
        hwnd: HWND,
        pub genislik: usize,
        pub yukseklik: usize,
        dc: HDC,
        bmp: HBITMAP,
        eski: HGDIOBJ,
        bit: *mut u8,
        veri: Vec<u8>,
        son_denetim: Instant,
    }

    unsafe impl Send for Yakalayici {}

    impl Yakalayici {
        pub fn yeni(h: isize) -> ResultType<Self> {
            let hwnd = h as HWND;
            if unsafe { IsWindow(hwnd) } == 0 {
                bail!("paylasilan pencere kapanmis");
            }
            let (genislik, yukseklik) = istemci_boyutu(hwnd).unwrap_or((1280, 720));
            unsafe {
                let ekran = GetDC(ptr::null_mut());
                let dc = CreateCompatibleDC(ekran);
                ReleaseDC(ptr::null_mut(), ekran);
                let mut bi: BITMAPINFO = mem::zeroed();
                bi.bmiHeader.biSize = mem::size_of::<BITMAPINFOHEADER>() as u32;
                bi.bmiHeader.biWidth = genislik as i32;
                bi.bmiHeader.biHeight = -(yukseklik as i32);
                bi.bmiHeader.biPlanes = 1;
                bi.bmiHeader.biBitCount = 32;
                bi.bmiHeader.biCompression = BI_RGB;
                let mut bit: *mut winapi::ctypes::c_void = ptr::null_mut();
                let bmp = CreateDIBSection(dc, &bi, DIB_RGB_COLORS, &mut bit, ptr::null_mut(), 0);
                if dc.is_null() || bmp.is_null() || bit.is_null() {
                    if !bmp.is_null() {
                        DeleteObject(bmp as _);
                    }
                    if !dc.is_null() {
                        DeleteDC(dc);
                    }
                    bail!("pencere yakalama tamponu kurulamadi");
                }
                let eski = SelectObject(dc, bmp as _);
                Ok(Self {
                    hwnd,
                    genislik,
                    yukseklik,
                    dc,
                    bmp,
                    eski,
                    bit: bit as *mut u8,
                    veri: vec![0; genislik * yukseklik * 4],
                    son_denetim: Instant::now(),
                })
            }
        }

        fn siyah(&mut self) {
            self.veri.fill(0);
            for p in self.veri.chunks_exact_mut(4) {
                p[3] = 255;
            }
        }

        fn imlec_ciz(&self) {
            unsafe {
                let mut ci: CURSORINFO = mem::zeroed();
                ci.cbSize = mem::size_of::<CURSORINFO>() as u32;
                if GetCursorInfo(&mut ci) == 0 || ci.flags & CURSOR_SHOWING == 0 {
                    return;
                }
                let mut p = ci.ptScreenPos;
                if ScreenToClient(self.hwnd, &mut p) == 0 {
                    return;
                }
                if p.x < 0 || p.y < 0 || p.x >= self.genislik as i32 || p.y >= self.yukseklik as i32 {
                    return;
                }
                let mut ii: ICONINFO = mem::zeroed();
                if GetIconInfo(ci.hCursor as HICON, &mut ii) == 0 {
                    return;
                }
                if !ii.hbmMask.is_null() {
                    DeleteObject(ii.hbmMask as _);
                }
                if !ii.hbmColor.is_null() {
                    DeleteObject(ii.hbmColor as _);
                }
                DrawIconEx(
                    self.dc,
                    p.x - ii.xHotspot as i32,
                    p.y - ii.yHotspot as i32,
                    ci.hCursor as HICON,
                    0,
                    0,
                    0,
                    ptr::null_mut(),
                    0x0003, // DI_NORMAL (winapi 0.3 tanımlamaz)
                );
            }
        }
    }

    impl Drop for Yakalayici {
        fn drop(&mut self) {
            unsafe {
                SelectObject(self.dc, self.eski);
                DeleteObject(self.bmp as _);
                DeleteDC(self.dc);
            }
        }
    }

    impl TraitCapturer for Yakalayici {
        fn frame<'a>(&'a mut self, _timeout: std::time::Duration) -> io::Result<Frame<'a>> {
            // Seçim değiştiyse ya da pencere boyutu değiştiyse servis yeniden kurulur (yeni boyut).
            if self.son_denetim.elapsed().as_millis() >= 500 {
                self.son_denetim = Instant::now();
                if secili() != Some(self.hwnd as isize) {
                    return Err(io::Error::new(io::ErrorKind::Other, "paylasilan pencere degisti"));
                }
                let kapali = unsafe { IsWindow(self.hwnd) == 0 || IsIconic(self.hwnd) != 0 };
                if !kapali && istemci_boyutu(self.hwnd) != Some((self.genislik, self.yukseklik)) {
                    return Err(io::Error::new(io::ErrorKind::Other, "pencere boyutu degisti"));
                }
            }
            let kapali = unsafe { IsWindow(self.hwnd) == 0 || IsIconic(self.hwnd) != 0 };
            let tamam = !kapali
                && unsafe { PrintWindow(self.hwnd, self.dc, PW_CLIENTONLY | PW_RENDERFULLCONTENT) } != 0;
            if tamam {
                self.imlec_ciz();
                unsafe {
                    GdiFlush();
                    ptr::copy_nonoverlapping(self.bit, self.veri.as_mut_ptr(), self.veri.len());
                }
                // GDI alfa kanalını boş bırakır; kodlayıcıya opak ver.
                for p in self.veri.chunks_exact_mut(4) {
                    p[3] = 255;
                }
            } else {
                self.siyah();
            }
            Ok(Frame::PixelBuffer(PixelBuffer::with_BGRA(
                &self.veri,
                self.genislik,
                self.yukseklik,
            )))
        }

        fn is_gdi(&self) -> bool {
            false
        }

        fn set_gdi(&mut self) -> bool {
            false
        }

        #[cfg(feature = "vram")]
        fn device(&self) -> scrap::AdapterDevice {
            scrap::AdapterDevice::default()
        }

        #[cfg(feature = "vram")]
        fn set_output_texture(&mut self, _texture: bool) {}
    }
}
