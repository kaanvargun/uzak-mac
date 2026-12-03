// Gomulu oyun sunucusu (Apollo, "UzakOyun.exe"): Uzak servisi kullanici oturumunda SYSTEM olarak calistirir.
use hbb_common::{bail, config::Config, log, rand::Rng, ResultType};
use std::{
    path::PathBuf,
    sync::atomic::{AtomicBool, Ordering},
    time::{Duration, Instant},
};
use winapi::{
    shared::minwindef::DWORD,
    um::{
        handleapi::CloseHandle,
        minwinbase::STILL_ACTIVE,
        processthreadsapi::{GetExitCodeProcess, TerminateProcess},
        winnt::HANDLE,
    },
};

pub const WEB_KULLANICI: &str = "uzak";
pub const TABAN_PORT: u16 = 47989;
const EXE: &str = "UzakOyun.exe";
const OTURUM_YOK: DWORD = 0xFFFFFFFF;

static DURDUR: AtomicBool = AtomicBool::new(false);
static CALISIYOR: AtomicBool = AtomicBool::new(false);

fn exe_yolu() -> Option<PathBuf> {
    let p = std::env::current_exe().ok()?.parent()?.join("oyun").join(EXE);
    p.exists().then_some(p)
}

pub fn klasor() -> PathBuf {
    Config::path("oyun-host")
}

fn conf_yolu() -> PathBuf {
    klasor().join("uzak-oyun.conf")
}

fn sifre_yolu() -> PathBuf {
    klasor().join("web.key")
}

/// Apollo web API sifresi (yalniz SYSTEM klasorunden okunur; --server sureci de SYSTEM).
pub fn web_sifre() -> Option<String> {
    let s = std::fs::read_to_string(sifre_yolu()).ok()?;
    let s = s.trim().to_owned();
    (!s.is_empty()).then_some(s)
}

fn ileri(p: PathBuf) -> String {
    p.to_string_lossy().replace('\\', "/")
}

fn conf_yaz() -> ResultType<()> {
    let k = klasor();
    std::fs::create_dir_all(&k)?;
    let ad = crate::common::hostname().replace(['\r', '\n'], "");
    let icerik = format!(
        "sunshine_name = {ad}\n\
         port = {TABAN_PORT}\n\
         origin_web_ui_allowed = pc\n\
         system_tray = disabled\n\
         file_state = {}\n\
         credentials_file = {}\n\
         pkey = {}\n\
         cert = {}\n\
         file_apps = {}\n\
         log_path = {}\n",
        ileri(k.join("sunshine_state.json")),
        ileri(k.join("sunshine_state.json")),
        ileri(k.join("credentials").join("cakey.pem")),
        ileri(k.join("credentials").join("cacert.pem")),
        ileri(k.join("apps.json")),
        ileri(k.join("uzak-oyun.log")),
    );
    // Apollo ozel file_apps yoluna varsayilan apps.json'u kopyalamiyor (conf okunmadan kopyaliyor).
    let apps = k.join("apps.json");
    if !apps.exists() {
        std::fs::write(
            &apps,
            r#"{"env":{},"apps":[{"name":"Desktop","image-path":"desktop.png"}]}"#,
        )?;
    }
    let yol = conf_yolu();
    if std::fs::read_to_string(&yol).ok().as_deref() != Some(icerik.as_str()) {
        std::fs::write(&yol, icerik)?;
    }
    Ok(())
}

fn sifre_hazirla(exe: &PathBuf) -> ResultType<()> {
    if web_sifre().is_some() {
        return Ok(());
    }
    use std::os::windows::process::CommandExt;
    let sifre: String = hbb_common::rand::thread_rng()
        .sample_iter(&hbb_common::rand::distributions::Alphanumeric)
        .take(32)
        .map(char::from)
        .collect();
    let durum = std::process::Command::new(exe)
        .current_dir(exe.parent().unwrap_or(exe))
        .arg(conf_yolu())
        .args(["--creds", WEB_KULLANICI, &sifre])
        .creation_flags(0x08000000) // CREATE_NO_WINDOW
        .status()?;
    if !durum.success() {
        bail!("UzakOyun --creds basarisiz: {:?}", durum.code());
    }
    std::fs::write(sifre_yolu(), &sifre)?;
    Ok(())
}

fn kapat(h: &mut HANDLE) {
    if !h.is_null() {
        unsafe {
            TerminateProcess(*h, 0);
            CloseHandle(*h);
        }
        *h = std::ptr::null_mut();
    }
}

fn yasiyor(h: HANDLE) -> bool {
    if h.is_null() {
        return false;
    }
    let mut kod: DWORD = 0;
    unsafe { GetExitCodeProcess(h, &mut kod) != 0 && kod == STILL_ACTIVE }
}

/// Uzak servisi calisirken cagrilir; Apollo'yu aktif oturumda tutar.
pub fn baslat() {
    if CALISIYOR.swap(true, Ordering::SeqCst) {
        return;
    }
    DURDUR.store(false, Ordering::SeqCst);
    std::thread::spawn(|| {
        if let Err(e) = dongu() {
            log::error!("oyun sunucusu: {e}");
        }
        CALISIYOR.store(false, Ordering::SeqCst);
    });
}

pub fn durdur() {
    DURDUR.store(true, Ordering::SeqCst);
    for _ in 0..30 {
        if !CALISIYOR.load(Ordering::SeqCst) {
            break;
        }
        std::thread::sleep(Duration::from_millis(100));
    }
}

fn dongu() -> ResultType<()> {
    let Some(exe) = exe_yolu() else {
        log::info!("oyun sunucusu yok ({EXE}), atlaniyor");
        return Ok(());
    };
    conf_yaz()?;
    sifre_hazirla(&exe)?;
    let cmd = format!("\"{}\" \"{}\"", exe.display(), conf_yolu().display());
    let mut h: HANDLE = std::ptr::null_mut();
    let mut oturum: DWORD = OTURUM_YOK;
    let mut son_baslatma: Option<Instant> = None;
    let mut hizli_cokme = 0u32;
    while !DURDUR.load(Ordering::SeqCst) {
        let simdi = super::windows::get_current_session_id(super::windows::is_share_rdp());
        if !h.is_null() && !yasiyor(h) {
            if son_baslatma.map_or(false, |t| t.elapsed() < Duration::from_secs(30)) {
                hizli_cokme += 1;
            } else {
                hizli_cokme = 0;
            }
            kapat(&mut h);
        }
        if simdi != OTURUM_YOK && (simdi != oturum || h.is_null()) {
            let bekle = Duration::from_secs(if hizli_cokme >= 3 { 60 } else { 3 });
            if son_baslatma.map_or(true, |t| t.elapsed() >= bekle) {
                kapat(&mut h);
                log::info!("oyun sunucusu baslatiliyor, oturum {simdi}");
                h = super::windows::launch_privileged_process(simdi, &cmd)
                    .unwrap_or(std::ptr::null_mut());
                oturum = simdi;
                son_baslatma = Some(Instant::now());
            }
        }
        std::thread::sleep(Duration::from_millis(1000));
    }
    kapat(&mut h);
    Ok(())
}
