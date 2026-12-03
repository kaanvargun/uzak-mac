// Uzak: dizüstü kapağı kapanınca Windows dahili ekranı kapatır ama listeden düşürmez; yakalama son
// karede donar. Uzak bağlantı varken kapak kapanırsa amyuni sanal ekranı takılır (Windows harici ekran
// görünce masaüstünü ona taşır), kapak açılınca çıkarılır. Oturum bitince connection.rs reset_all siler.
use hbb_common::log;
use std::{
    ptr::null_mut,
    sync::atomic::{AtomicBool, AtomicU8, Ordering},
    time::Duration,
};
use winapi::{
    shared::{
        guiddef::{IsEqualGUID, GUID},
        minwindef::{LPARAM, LRESULT, UINT, WPARAM},
        windef::HWND,
    },
    um::{
        libloaderapi::GetModuleHandleW,
        winuser::{
            CreateWindowExW, DefWindowProcW, DispatchMessageW, GetMessageW, RegisterClassW,
            RegisterPowerSettingNotification, TranslateMessage, DEVICE_NOTIFY_WINDOW_HANDLE, MSG,
            PBT_POWERSETTINGCHANGE, POWERBROADCAST_SETTING, WM_POWERBROADCAST, WNDCLASSW,
        },
    },
};

const GUID_LIDSWITCH_STATE_CHANGE: GUID = GUID {
    Data1: 0xba3e0f4d,
    Data2: 0xb817,
    Data3: 0x4094,
    Data4: [0xa2, 0xd1, 0xd5, 0x63, 0x79, 0xe6, 0xa0, 0xf3],
};

const BILINMIYOR: u8 = 2;
static KAPAK: AtomicU8 = AtomicU8::new(BILINMIYOR); // 0 kapalı, 1 açık
static BIZ_TAKTIK: AtomicBool = AtomicBool::new(false);
static BASLADI: AtomicBool = AtomicBool::new(false);

pub fn baslat() {
    if BASLADI.swap(true, Ordering::SeqCst) {
        return;
    }
    std::thread::spawn(pencere_dongusu);
    std::thread::spawn(denetle_dongusu);
}

fn genis(s: &str) -> Vec<u16> {
    s.encode_utf16().chain(std::iter::once(0)).collect()
}

unsafe extern "system" fn pencere_proc(h: HWND, m: UINT, w: WPARAM, l: LPARAM) -> LRESULT {
    if m == WM_POWERBROADCAST && w == PBT_POWERSETTINGCHANGE && l != 0 {
        let p = &*(l as *const POWERBROADCAST_SETTING);
        if IsEqualGUID(&p.PowerSetting, &GUID_LIDSWITCH_STATE_CHANGE) && p.DataLength >= 1 {
            let durum = if p.Data[0] == 0 { 0 } else { 1 };
            log::info!("uzak_kapak: kapak {}", if durum == 0 { "kapandi" } else { "acildi" });
            KAPAK.store(durum, Ordering::SeqCst);
        }
        return 1;
    }
    DefWindowProcW(h, m, w, l)
}

fn pencere_dongusu() {
    unsafe {
        let sinif = genis("UzakKapakPencere");
        let hinst = GetModuleHandleW(null_mut());
        let mut wc: WNDCLASSW = std::mem::zeroed();
        wc.lpfnWndProc = Some(pencere_proc);
        wc.hInstance = hinst;
        wc.lpszClassName = sinif.as_ptr();
        RegisterClassW(&wc);
        let h = CreateWindowExW(
            0,
            sinif.as_ptr(),
            sinif.as_ptr(),
            0,
            0,
            0,
            0,
            0,
            null_mut(),
            null_mut(),
            hinst,
            null_mut(),
        );
        if h.is_null() {
            log::error!("uzak_kapak: pencere olusturulamadi");
            return;
        }
        if RegisterPowerSettingNotification(
            h as _,
            &GUID_LIDSWITCH_STATE_CHANGE,
            DEVICE_NOTIFY_WINDOW_HANDLE,
        )
        .is_null()
        {
            log::error!("uzak_kapak: kapak bildirimi kaydedilemedi");
            return;
        }
        let mut msg: MSG = std::mem::zeroed();
        while GetMessageW(&mut msg, null_mut(), 0, 0) > 0 {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
    }
}

fn uzak_baglanti_var() -> bool {
    crate::server::AUTHED_CONNS
        .lock()
        .unwrap()
        .iter()
        .any(|c| c.conn_type == crate::server::AuthConnType::Remote)
}

fn denetle_dongusu() {
    use crate::virtual_display_manager::{amyuni_idd, is_amyuni_idd};
    if !is_amyuni_idd() {
        return;
    }
    loop {
        std::thread::sleep(Duration::from_millis(500));
        let kapali = KAPAK.load(Ordering::SeqCst) == 0;
        let taktik = BIZ_TAKTIK.load(Ordering::SeqCst);
        if kapali && !taktik && uzak_baglanti_var() {
            if amyuni_idd::get_monitor_count() > 0 {
                continue;
            }
            match amyuni_idd::plug_in_headless() {
                Ok(()) => {
                    log::info!("uzak_kapak: sanal ekran takildi");
                    BIZ_TAKTIK.store(true, Ordering::SeqCst);
                }
                Err(e) => log::error!("uzak_kapak: sanal ekran takilamadi: {}", e),
            }
        } else if taktik && (!kapali || amyuni_idd::get_monitor_count() == 0) {
            if !kapali && amyuni_idd::get_monitor_count() > 0 {
                match amyuni_idd::plug_out_monitor(-1, true, false) {
                    Ok(()) => log::info!("uzak_kapak: sanal ekran cikarildi"),
                    Err(e) => log::error!("uzak_kapak: sanal ekran cikarilamadi: {}", e),
                }
            }
            BIZ_TAKTIK.store(false, Ordering::SeqCst);
        }
    }
}
