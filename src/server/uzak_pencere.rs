//! Uzak: "Ekranımı paylaş"ta tek uygulama penceresi. Ayar `uzak-izle-pencere` = pencerenin HWND'si
//! (boşsa tüm ekran). İzleyiciler ayrı bir video servisine (VideoSource::Pencere) bağlanır; sahibin
//! kendi uzak oturumu monitör servisinde kalır. Windows'ta PrintWindow(PW_RENDERFULLCONTENT), Mac'te
//! CGWindowListCreateImage: üstüne başka pencere gelse de yalnız o pencere görünür. Pencere küçülür ya da
//! içerik alınamazsa (boş/siyah kare) son iyi kare gönderilmeye devam eder; hiç iyi kare yoksa siyah.
//! Asla tüm ekrana düşülmez.
use base::message_proto::DisplayInfo;
#[cfg_attr(not(any(windows, target_os = "macos")), allow(unused_imports))]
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
    #[cfg(target_os = "macos")]
    let liste: Vec<_> = mac::pencereler()
        .into_iter()
        .map(|(h, ad, uyg)| serde_json::json!({ "h": h.to_string(), "ad": ad, "uyg": uyg }))
        .collect();
    #[cfg(not(any(windows, target_os = "macos")))]
    let liste: Vec<serde_json::Value> = Vec::new();
    serde_json::Value::Array(liste).to_string()
}

#[cfg(any(windows, target_os = "macos"))]
pub fn yakalayici() -> ResultType<(Box<dyn scrap::TraitCapturer>, usize, usize)> {
    let Some(h) = secili() else {
        hbb_common::bail!("paylasilan pencere yok");
    };
    #[cfg(windows)]
    let c = win::Yakalayici::yeni(h)?;
    #[cfg(target_os = "macos")]
    let c = mac::Yakalayici::yeni(h)?;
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

    mod wgc {
        use windows::{
            core::{factory, Interface},
            Graphics::{
                Capture::{Direct3D11CaptureFramePool, GraphicsCaptureItem, GraphicsCaptureSession},
                DirectX::{Direct3D11::IDirect3DDevice, DirectXPixelFormat},
            },
            Win32::{
                Foundation::{HMODULE, HWND},
                Graphics::{
                    Direct3D::D3D_DRIVER_TYPE_HARDWARE,
                    Direct3D11::*,
                    Dxgi::IDXGIDevice,
                },
                System::WinRT::{
                    Direct3D11::{CreateDirect3D11DeviceFromDXGIDevice, IDirect3DDxgiInterfaceAccess},
                    Graphics::Capture::IGraphicsCaptureItemInterop,
                    RoInitialize, RO_INIT_MULTITHREADED,
                },
            },
        };

        pub struct Wgc {
            _cihaz: ID3D11Device,
            bag: ID3D11DeviceContext,
            havuz: Direct3D11CaptureFramePool,
            oturum: GraphicsCaptureSession,
            ara: Option<(ID3D11Texture2D, u32, u32)>,
            /// Son karenin (çift) boyutu; değişince servis yeniden kurulur.
            pub boyut: (usize, usize),
        }

        fn cift(w: i32, h: i32) -> (usize, usize) {
            ((w.max(2) as usize) & !1, (h.max(2) as usize) & !1)
        }

        impl Wgc {
            pub fn yeni(h: super::HWND) -> windows::core::Result<Self> {
                unsafe {
                    let _ = RoInitialize(RO_INIT_MULTITHREADED);
                    let mut cihaz = None;
                    let mut bag = None;
                    D3D11CreateDevice(
                        None,
                        D3D_DRIVER_TYPE_HARDWARE,
                        HMODULE::default(),
                        D3D11_CREATE_DEVICE_BGRA_SUPPORT,
                        None,
                        D3D11_SDK_VERSION,
                        Some(&mut cihaz),
                        None,
                        Some(&mut bag),
                    )?;
                    let cihaz: ID3D11Device = cihaz.ok_or_else(windows::core::Error::empty)?;
                    let bag: ID3D11DeviceContext = bag.ok_or_else(windows::core::Error::empty)?;
                    let dxgi: IDXGIDevice = cihaz.cast()?;
                    let d3d: IDirect3DDevice = CreateDirect3D11DeviceFromDXGIDevice(&dxgi)?.cast()?;
                    let interop = factory::<GraphicsCaptureItem, IGraphicsCaptureItemInterop>()?;
                    let oge: GraphicsCaptureItem = interop.CreateForWindow(HWND(h as _))?;
                    let olcu = oge.Size()?;
                    let havuz = Direct3D11CaptureFramePool::CreateFreeThreaded(
                        &d3d,
                        DirectXPixelFormat::B8G8R8A8UIntNormalized,
                        2,
                        olcu,
                    )?;
                    let oturum = havuz.CreateCaptureSession(&oge)?;
                    let _ = oturum.SetIsCursorCaptureEnabled(true);
                    let _ = oturum.SetIsBorderRequired(false);
                    oturum.StartCapture()?;
                    Ok(Self { _cihaz: cihaz, bag, havuz, oturum, ara: None, boyut: cift(olcu.Width, olcu.Height) })
                }
            }

            /// Yeni kare varsa `veri`ye (g x y BGRA, sol üstten kırpılarak) yazar.
            pub fn kare(&mut self, veri: &mut [u8], g: usize, y: usize) -> bool {
                self.dene(veri, g, y).unwrap_or(false)
            }

            fn dene(&mut self, veri: &mut [u8], g: usize, y: usize) -> windows::core::Result<bool> {
                let Ok(kare) = self.havuz.TryGetNextFrame() else {
                    return Ok(false);
                };
                let erisim: IDirect3DDxgiInterfaceAccess = kare.Surface()?.cast()?;
                let doku: ID3D11Texture2D = unsafe { erisim.GetInterface()? };
                let mut d = D3D11_TEXTURE2D_DESC::default();
                unsafe { doku.GetDesc(&mut d) };
                // Havuz ilk boyutta kalır; pencere büyürse içerik boyutu değişir.
                let icerik = kare.ContentSize()?;
                self.boyut = cift(icerik.Width, icerik.Height);
                if self.ara.as_ref().map(|a| (a.1, a.2)) != Some((d.Width, d.Height)) {
                    let mut a = d;
                    a.MipLevels = 1;
                    a.ArraySize = 1;
                    a.SampleDesc.Count = 1;
                    a.SampleDesc.Quality = 0;
                    a.Usage = D3D11_USAGE_STAGING;
                    a.BindFlags = 0;
                    a.CPUAccessFlags = D3D11_CPU_ACCESS_READ.0 as u32;
                    a.MiscFlags = 0;
                    let mut t = None;
                    unsafe { self._cihaz.CreateTexture2D(&a, None, Some(&mut t))? };
                    let t = t.ok_or_else(windows::core::Error::empty)?;
                    self.ara = Some((t, d.Width, d.Height));
                }
                let ara = &self.ara.as_ref().unwrap().0;
                unsafe {
                    self.bag.CopyResource(ara, &doku);
                    let mut m = D3D11_MAPPED_SUBRESOURCE::default();
                    self.bag.Map(ara, 0, D3D11_MAP_READ, 0, Some(&mut m))?;
                    let cw = (d.Width as usize).min(g);
                    let ch = (d.Height as usize).min(y);
                    let satir = m.RowPitch as usize;
                    let kaynak = m.pData as *const u8;
                    if cw < g || ch < y {
                        veri.fill(0);
                    }
                    for r in 0..ch {
                        std::ptr::copy_nonoverlapping(
                            kaynak.add(r * satir),
                            veri.as_mut_ptr().add(r * g * 4),
                            cw * 4,
                        );
                    }
                    self.bag.Unmap(ara, 0);
                }
                for p in veri.chunks_exact_mut(4) {
                    p[3] = 255;
                }
                Ok(true)
            }
        }

        impl Drop for Wgc {
            fn drop(&mut self) {
                let _ = self.oturum.Close();
                let _ = self.havuz.Close();
            }
        }
    }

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

    /// Küçültülmüş pencere: istemci alanı 0x0, WGC boyutu da güvenilmez -> kodlayıcı 2x2 gibi
    /// geçersiz boyutla kurulup hiç kare çıkmıyordu (yeni izleyici yalnız ses alıyordu).
    /// Pencerenin eski (geri yüklenince alacağı) boyutu kullanılır; açılınca boyut değişimi servisi yeniler.
    fn kucuk_boyut(h: HWND) -> Option<(usize, usize)> {
        if unsafe { IsIconic(h) } == 0 {
            return None;
        }
        let mut wp: WINDOWPLACEMENT = unsafe { mem::zeroed() };
        wp.length = mem::size_of::<WINDOWPLACEMENT>() as u32;
        let r = if unsafe { GetWindowPlacement(h, &mut wp) } != 0 { wp.rcNormalPosition } else { unsafe { mem::zeroed() } };
        let g = ((r.right - r.left).max(320) as usize) & !1;
        let y = ((r.bottom - r.top).max(240) as usize) & !1;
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
        iyi_var: bool,
        wgc: Option<wgc::Wgc>,
        // Pencere ön planda tam ekransa (film) monitör yakalanır: PrintWindow/WGC SYSTEM
        // altında tam ekran donanım videoyu siyah verir, ekran yakalama vermez.
        ekran: Option<scrap::Capturer>,
    }

    /// Pencere bulunduğu monitörü tamamen kaplıyor ve orada en üstteyse monitörün sol-üst köşesi
    /// (ikinci monitörde ön planda olmayan tam ekran film de sayılır).
    fn tam_ekran(h: HWND) -> Option<(i32, i32)> {
        unsafe {
            if IsWindowVisible(h) == 0 || IsIconic(h) != 0 {
                return None;
            }
            let mut r: RECT = mem::zeroed();
            if GetWindowRect(h, &mut r) == 0 {
                return None;
            }
            let mon = MonitorFromWindow(h, MONITOR_DEFAULTTONULL);
            if mon.is_null() {
                return None;
            }
            let mut mi: MONITORINFO = mem::zeroed();
            mi.cbSize = mem::size_of::<MONITORINFO>() as u32;
            if GetMonitorInfoW(mon, &mut mi) == 0 {
                return None;
            }
            let m = mi.rcMonitor;
            if !(r.left <= m.left && r.top <= m.top && r.right >= m.right && r.bottom >= m.bottom) {
                return None;
            }
            // Üstünde başka pencere varsa monitör görüntüsü onu da gösterirdi.
            let (gx, gy) = ((m.right - m.left) / 8, (m.bottom - m.top) / 8);
            let noktalar = [
                ((m.left + m.right) / 2, (m.top + m.bottom) / 2),
                (m.left + gx, m.top + gy),
                (m.right - gx, m.top + gy),
                (m.left + gx, m.bottom - gy),
                (m.right - gx, m.bottom - gy),
            ];
            // Uzak çizim katmanı (yakalamaya girmez) ve köşedeki küçük bir pencere (Uzak paneli)
            // engel sayılmaz: orta nokta + köşelerin en az üçü.
            let bizim = |x: i32, y: i32| {
                let k = GetAncestor(WindowFromPoint(POINT { x, y }), GA_ROOT);
                if k == h {
                    return true;
                }
                let mut ad = [0u16; 32];
                let n = GetWindowTextW(k, ad.as_mut_ptr(), ad.len() as i32).max(0) as usize;
                String::from_utf16_lossy(&ad[..n]) == "RustDesk whiteboard"
            };
            let (orta, koseler) = noktalar.split_first()?;
            (bizim(orta.0, orta.1) && koseler.iter().filter(|&&(x, y)| bizim(x, y)).count() >= 3)
                .then_some((m.left, m.top))
        }
    }

    fn ekran_yakalayici(kose: (i32, i32)) -> Option<scrap::Capturer> {
        let Some(d) = scrap::Display::all()
            .ok()
            .and_then(|v| v.into_iter().find(|d| d.origin() == kose))
        else {
            hbb_common::throttled_log!(
                std::time::Duration::from_secs(60),
                warn,
                "uzak pencere: tam ekran monitoru bulunamadi {:?}",
                kose
            );
            return None;
        };
        match scrap::Capturer::new(d) {
            #[allow(unused_mut)]
            Ok(mut c) => {
                #[cfg(feature = "vram")]
                c.set_output_texture(false);
                Some(c)
            }
            Err(e) => {
                hbb_common::log::warn!("uzak pencere: tam ekran yakalama kurulamadi: {e}");
                None
            }
        }
    }

    unsafe impl Send for Yakalayici {}

    impl Yakalayici {
        pub fn yeni(h: isize) -> ResultType<Self> {
            let hwnd = h as HWND;
            if unsafe { IsWindow(hwnd) } == 0 {
                bail!("paylasilan pencere kapanmis");
            }
            let wgc = match wgc::Wgc::yeni(hwnd) {
                Ok(w) => Some(w),
                Err(e) => {
                    hbb_common::log::warn!("uzak pencere: WGC yok, PrintWindow: {e}");
                    None
                }
            };
            let (genislik, yukseklik) = match (kucuk_boyut(hwnd), &wgc) {
                (Some(b), _) => b,
                (None, Some(w)) => w.boyut,
                (None, None) => istemci_boyutu(hwnd).unwrap_or((1280, 720)),
            };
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
                    // İlk karede hemen denetle (tam ekran film ilk karede siyah gitmesin).
                    son_denetim: Instant::now()
                        .checked_sub(std::time::Duration::from_secs(1))
                        .unwrap_or_else(Instant::now),
                    iyi_var: false,
                    wgc,
                    ekran: None,
                })
            }
        }

        /// PrintWindow bazı uygulamalarda (arkada kalan/küçülen pencere) boş kare döner.
        fn bos_mu(&self) -> bool {
            let n = self.genislik * self.yukseklik;
            let b = unsafe { std::slice::from_raw_parts(self.bit, n * 4) };
            (0..n).step_by(97).all(|i| b[i * 4] == 0 && b[i * 4 + 1] == 0 && b[i * 4 + 2] == 0)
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
        fn frame<'a>(&'a mut self, timeout: std::time::Duration) -> io::Result<Frame<'a>> {
            // Seçim değiştiyse ya da pencere boyutu değiştiyse servis yeniden kurulur (yeni boyut).
            if self.son_denetim.elapsed().as_millis() >= 500 {
                self.son_denetim = Instant::now();
                if secili() != Some(self.hwnd as isize) {
                    return Err(io::Error::new(io::ErrorKind::Other, "paylasilan pencere degisti"));
                }
                if self.wgc.is_none() && self.ekran.is_none() {
                    if let Some(kose) = tam_ekran(self.hwnd) {
                        self.ekran = ekran_yakalayici(kose);
                    }
                }
                if let Some(w) = self.wgc.as_ref().filter(|_| unsafe { IsIconic(self.hwnd) } == 0) {
                    if w.boyut != (self.genislik, self.yukseklik) {
                        return Err(io::Error::new(io::ErrorKind::Other, "pencere boyutu degisti"));
                    }
                }
                let kapali = unsafe { IsWindow(self.hwnd) == 0 || IsIconic(self.hwnd) != 0 };
                if self.wgc.is_none()
                    && !kapali
                    && istemci_boyutu(self.hwnd) != Some((self.genislik, self.yukseklik))
                {
                    return Err(io::Error::new(io::ErrorKind::Other, "pencere boyutu degisti"));
                }
            }
            // Başka pencere öne gelince bir kare bile sızmasın: her karede denetle.
            if self.ekran.is_some() && tam_ekran(self.hwnd).is_none() {
                self.ekran = None;
            }
            if let Some(c) = self.ekran.as_mut() {
                let (g, y, veri) = (self.genislik, self.yukseklik, &mut self.veri);
                let mut bozuk = false;
                match c.frame(timeout) {
                    Ok(Frame::PixelBuffer(p)) => {
                        use scrap::TraitPixelBuffer;
                        let (pg, py, ps) = (p.width().min(g), p.height().min(y), p.stride());
                        let adim = ps.first().copied().unwrap_or(p.width() * 4);
                        let kaynak = p.data();
                        for satir in 0..py {
                            let k = &kaynak[satir * adim..satir * adim + pg * 4];
                            veri[satir * g * 4..satir * g * 4 + pg * 4].copy_from_slice(k);
                        }
                        for px in veri.chunks_exact_mut(4) {
                            px[3] = 255;
                        }
                        self.iyi_var = true;
                    }
                    Ok(_) => {}
                    Err(e) if e.kind() == io::ErrorKind::WouldBlock => {}
                    Err(_) => bozuk = true,
                }
                if bozuk {
                    self.ekran = None;
                }
                if !self.iyi_var {
                    self.siyah();
                }
                return Ok(Frame::PixelBuffer(PixelBuffer::with_BGRA(
                    &self.veri,
                    self.genislik,
                    self.yukseklik,
                )));
            }
            if let Some(w) = self.wgc.as_mut() {
                // Windows Graphics Capture: pencere arkada kalsa da canlı. Yeni kare yoksa
                // (pencere değişmedi ya da küçültüldü) son kare tekrar gider.
                if w.kare(&mut self.veri, self.genislik, self.yukseklik) {
                    self.iyi_var = true;
                } else if !self.iyi_var {
                    self.siyah();
                }
                return Ok(Frame::PixelBuffer(PixelBuffer::with_BGRA(
                    &self.veri,
                    self.genislik,
                    self.yukseklik,
                )));
            }
            let kapali = unsafe { IsWindow(self.hwnd) == 0 || IsIconic(self.hwnd) != 0 };
            let tamam = !kapali
                && unsafe { PrintWindow(self.hwnd, self.dc, PW_CLIENTONLY | PW_RENDERFULLCONTENT) } != 0
                && {
                    unsafe { GdiFlush() };
                    !self.bos_mu()
                };
            if tamam {
                self.iyi_var = true;
                self.imlec_ciz();
                unsafe {
                    GdiFlush();
                    ptr::copy_nonoverlapping(self.bit, self.veri.as_mut_ptr(), self.veri.len());
                }
                // GDI alfa kanalını boş bırakır; kodlayıcıya opak ver.
                for p in self.veri.chunks_exact_mut(4) {
                    p[3] = 255;
                }
            } else if !self.iyi_var {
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

#[cfg(target_os = "macos")]
mod mac {
    use super::secili;
    use cocoa::base::id;
    use core_graphics::display::{
        CFArrayGetCount, CFArrayGetValueAtIndex, CFRelease, CGWindowListCopyWindowInfo,
    };
    use core_graphics::geometry::{CGPoint, CGRect, CGSize};
    use core_graphics::image::CGImage;
    use core_graphics::window::{
        create_image, kCGWindowLayer, kCGWindowName, kCGWindowNumber, kCGWindowOwnerName,
        kCGWindowOwnerPID,
    };
    use hbb_common::ResultType;
    use objc::{msg_send, sel, sel_impl};
    use scrap::{Frame, PixelBuffer, TraitCapturer};
    use std::{ffi::CStr, io, os::raw::c_char, time::Instant};

    // core-graphics 0.22'deki liste sabitleri yanlış; Apple değerleri:
    const EKRANDAKILER: u32 = 1 << 0; // kCGWindowListOptionOnScreenOnly
    const PENCERE_DAHIL: u32 = 1 << 3; // kCGWindowListOptionIncludingWindow
    const MASAUSTU_HARIC: u32 = 1 << 4; // kCGWindowListOptionExcludeDesktopElements
    const CERCEVESIZ: u32 = 1 << 0; // kCGWindowImageBoundsIgnoreFraming
    const NOMINAL: u32 = 1 << 4; // kCGWindowImageNominalResolution

    unsafe fn metin(d: id, anahtar: id) -> String {
        let v: id = msg_send![d, valueForKey: anahtar];
        if v.is_null() {
            return String::new();
        }
        let p: *const c_char = msg_send![v, UTF8String];
        if p.is_null() {
            return String::new();
        }
        CStr::from_ptr(p).to_string_lossy().into_owned()
    }

    unsafe fn sayi(d: id, anahtar: id) -> Option<i64> {
        let v: id = msg_send![d, valueForKey: anahtar];
        if v.is_null() {
            return None;
        }
        let n: i64 = msg_send![v, longLongValue];
        Some(n)
    }

    pub fn pencereler() -> Vec<(isize, String, String)> {
        let mut liste = Vec::new();
        let ben = std::process::id() as i64;
        unsafe {
            let dizi = CGWindowListCopyWindowInfo(EKRANDAKILER | MASAUSTU_HARIC, 0);
            if dizi.is_null() {
                return liste;
            }
            for i in 0..CFArrayGetCount(dizi) {
                let w: id = CFArrayGetValueAtIndex(dizi, i) as _;
                if sayi(w, kCGWindowLayer as id) != Some(0) {
                    continue;
                }
                if sayi(w, kCGWindowOwnerPID as id) == Some(ben) {
                    continue;
                }
                let Some(no) = sayi(w, kCGWindowNumber as id) else {
                    continue;
                };
                let uyg = metin(w, kCGWindowOwnerName as id);
                let ad = metin(w, kCGWindowName as id);
                if uyg.is_empty() && ad.is_empty() {
                    continue;
                }
                let ad = if ad.is_empty() { uyg.clone() } else { ad };
                liste.push((no as isize, ad, uyg));
            }
            CFRelease(dizi as _);
        }
        liste
    }

    fn goruntu(no: u32) -> Option<CGImage> {
        // CGRectNull: pencerenin kendi sınırları.
        let bos = CGRect::new(
            &CGPoint::new(f64::INFINITY, f64::INFINITY),
            &CGSize::new(0., 0.),
        );
        create_image(bos, PENCERE_DAHIL, no, CERCEVESIZ | NOMINAL)
            .filter(|g| g.width() >= 4 && g.height() >= 4 && g.bits_per_pixel() == 32)
    }

    fn cift(g: &CGImage) -> (usize, usize) {
        (g.width() & !1, g.height() & !1)
    }

    pub struct Yakalayici {
        no: u32,
        pub genislik: usize,
        pub yukseklik: usize,
        veri: Vec<u8>,
        son_denetim: Instant,
        iyi_var: bool,
    }

    impl Yakalayici {
        pub fn yeni(h: isize) -> ResultType<Self> {
            let no = h as u32;
            let (genislik, yukseklik) = goruntu(no).map(|g| cift(&g)).unwrap_or((1280, 720));
            let mut y = Self {
                no,
                genislik,
                yukseklik,
                veri: vec![0; genislik * yukseklik * 4],
                son_denetim: Instant::now(),
                iyi_var: false,
            };
            y.siyah();
            Ok(y)
        }

        fn siyah(&mut self) {
            self.veri.fill(0);
            for p in self.veri.chunks_exact_mut(4) {
                p[3] = 255;
            }
        }

        /// Görüntüyü tampona kopyalar (BGRA). Boş/siyah görüntüde false.
        fn kopyala(&mut self, g: &CGImage) -> bool {
            let (w, h, satir) = (g.width(), g.height(), g.bytes_per_row());
            let veri = g.data();
            let b = veri.bytes();
            let cw = w.min(self.genislik);
            let ch = h.min(self.yukseklik);
            if b.len() < (ch - 1) * satir + cw * 4 {
                return false;
            }
            let dolu = (0..ch)
                .step_by(7)
                .any(|y| b[y * satir..y * satir + cw * 4].chunks_exact(4).step_by(13).any(|p| p[0] | p[1] | p[2] != 0));
            if !dolu {
                return false;
            }
            if cw < self.genislik || ch < self.yukseklik {
                self.siyah();
            }
            let g4 = self.genislik * 4;
            for y in 0..ch {
                self.veri[y * g4..y * g4 + cw * 4].copy_from_slice(&b[y * satir..y * satir + cw * 4]);
            }
            for p in self.veri.chunks_exact_mut(4) {
                p[3] = 255;
            }
            true
        }
    }

    impl TraitCapturer for Yakalayici {
        fn frame<'a>(&'a mut self, _timeout: std::time::Duration) -> io::Result<Frame<'a>> {
            let g = goruntu(self.no);
            if self.son_denetim.elapsed().as_millis() >= 500 {
                self.son_denetim = Instant::now();
                if secili() != Some(self.no as isize) {
                    return Err(io::Error::new(io::ErrorKind::Other, "paylasilan pencere degisti"));
                }
                if let Some(g) = &g {
                    if cift(g) != (self.genislik, self.yukseklik) {
                        return Err(io::Error::new(io::ErrorKind::Other, "pencere boyutu degisti"));
                    }
                }
            }
            let tamam = g.map(|g| self.kopyala(&g)).unwrap_or(false);
            if tamam {
                self.iyi_var = true;
            } else if !self.iyi_var {
                self.siyah();
            }
            Ok(Frame::PixelBuffer(PixelBuffer::with_BGRA(
                &self.veri,
                self.genislik,
                self.yukseklik,
            )))
        }

        #[cfg(feature = "vram")]
        fn device(&self) -> scrap::AdapterDevice {
            scrap::AdapterDevice::default()
        }

        #[cfg(feature = "vram")]
        fn set_output_texture(&mut self, _texture: bool) {}
    }
}
