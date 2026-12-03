//! Uzak: translate kipinde yazılan karakteri host düzenindeki gerçek tuşla basılı tutar.
//! RustDesk karakterleri KEYEVENTF_UNICODE ile tek seferde yazar; oyunlar (WASD) bunu basılı
//! tuş olarak görmez. Karakter host düzeninde Shift'li/Shift'siz tek tuşla yazılabiliyorsa o tuş
//! basılır ve istemcinin aynı fiziksel tuşu bırakmasıyla bırakılır. AltGr/Ctrl gereken
//! karakterler (@, €, { ...) ve uymayan Shift durumu eski unicode yoluna düşer.
use std::{collections::HashMap, sync::Mutex};
use winapi::um::winuser::{
    GetAsyncKeyState, MapVirtualKeyW, SendInput, VkKeyScanW, INPUT, INPUT_KEYBOARD, KEYEVENTF_KEYUP,
    MAPVK_VK_TO_VSC, VK_CONTROL, VK_LWIN, VK_MENU, VK_RWIN, VK_SHIFT,
};

lazy_static::lazy_static! {
    static ref BASILI: Mutex<HashMap<u32, u16>> = Default::default();
}

fn basili_mi(vk: i32) -> bool {
    unsafe { GetAsyncKeyState(vk) < 0 }
}

fn gonder(vk: u16, bas: bool) {
    unsafe {
        let mut g: INPUT = std::mem::zeroed();
        g.type_ = INPUT_KEYBOARD;
        let k = g.u.ki_mut();
        k.wVk = vk;
        k.wScan = MapVirtualKeyW(vk as u32, MAPVK_VK_TO_VSC) as u16;
        k.dwFlags = if bas { 0 } else { KEYEVENTF_KEYUP };
        SendInput(1, &mut g, std::mem::size_of::<INPUT>() as i32);
    }
}

/// seq basışı. true dönerse işlendi (unicode yazımı yapılmamalı).
pub fn bas(seq: &str, konum: u32) -> bool {
    let mut k = seq.chars();
    let (Some(c), None) = (k.next(), k.next()) else { return false };
    if konum == 0 || (c as u32) > 0xFFFF || c.is_control() {
        return false;
    }
    if [VK_CONTROL, VK_MENU, VK_LWIN, VK_RWIN].iter().any(|v| basili_mi(*v)) {
        return false;
    }
    let r = unsafe { VkKeyScanW(c as u16) };
    if r == -1 {
        return false;
    }
    let vk = (r & 0xFF) as u16;
    let durum = (r >> 8) & 0xFF;
    // 1 = Shift, 2 = Ctrl, 4 = Alt (AltGr = Ctrl+Alt).
    if durum & 6 != 0 || (durum & 1 != 0) != basili_mi(VK_SHIFT) {
        return false;
    }
    gonder(vk, true);
    BASILI.lock().unwrap().insert(konum, vk);
    true
}

/// Fiziksel tuş bırakıldı. Bu tuşla bir karakter basılı tutuluyorsa onu bırakır.
pub fn birak(konum: u32) -> bool {
    let Some(vk) = BASILI.lock().unwrap().remove(&konum) else { return false };
    gonder(vk, false);
    true
}

/// Bağlantı kopunca basılı kalan tuşları bırakır.
pub fn hepsini_birak() {
    for (_, vk) in BASILI.lock().unwrap().drain() {
        gonder(vk, false);
    }
}
