// moonlight-common-c (GPL-3, telif notları kaynakta) statik derlenir ve bindgen ile bağlanır.
use std::{env, path::PathBuf};

fn main() {
    let manifest = PathBuf::from(env::var("CARGO_MANIFEST_DIR").unwrap());
    println!("cargo:rerun-if-env-changed=MOONLIGHT_COMMON_C");
    // Yerel Windows ağacında src\moonlight-common-c, depoda (CI) third/moonlight-common-c.
    let mlc = env::var("MOONLIGHT_COMMON_C").map(PathBuf::from).unwrap_or_else(|_| {
        let yerel = manifest.join("../../../moonlight-common-c");
        if yerel.exists() {
            yerel
        } else {
            manifest.join("../../third/moonlight-common-c")
        }
    });
    let mlc = mlc.canonicalize().expect("moonlight-common-c bulunamadi");
    // cl.exe `\\?\` önekli yolları kabul etmiyor
    let mlc = PathBuf::from(mlc.to_string_lossy().trim_start_matches(r"\\?\").to_string());
    let target_os = env::var("CARGO_CFG_TARGET_OS").unwrap();
    let msvc = env::var("CARGO_CFG_TARGET_ENV").unwrap() == "msvc";

    // openssl-sys `links = "openssl"` -> DEP_OPENSSL_INCLUDE
    let ssl_inc = env::var("DEP_OPENSSL_INCLUDE").ok();

    let mut b = cc::Build::new();
    for dir in ["src", "enet", "nanors"] {
        println!("cargo:rerun-if-changed={}", mlc.join(dir).display());
    }
    for e in std::fs::read_dir(mlc.join("src")).unwrap() {
        let p = e.unwrap().path();
        if p.extension().map_or(false, |x| x == "c") {
            b.file(p);
        }
    }
    for f in ["callbacks", "compress", "host", "list", "packet", "peer", "protocol"] {
        b.file(mlc.join(format!("enet/{f}.c")));
    }
    b.file(mlc.join(if target_os == "windows" { "enet/win32.c" } else { "enet/unix.c" }));
    b.file(mlc.join("nanors/rs.c"))
        .file(mlc.join("nanors/deps/obl/oblas_common.c"))
        .file(mlc.join("nanors/deps/obl/oblas_lite.c"));
    b.include(mlc.join("src"))
        .include(mlc.join("enet/include"))
        .include(mlc.join("nanors"))
        .include(mlc.join("nanors/deps"))
        .include(mlc.join("nanors/deps/obl"));
    if let Some(i) = &ssl_inc {
        for p in env::split_paths(i) {
            b.include(p);
        }
    }
    b.define("NDEBUG", None)
        .define("HAS_GETADDRINFO", "1")
        .define("HAS_GETNAMEINFO", "1")
        .define("HAS_INET_PTON", "1")
        .define("HAS_INET_NTOP", "1");
    if target_os == "windows" {
        b.define("HAS_QOS_FLOWID", "1").define("HAS_PQOS_FLOWID", "1");
    } else {
        b.define("HAS_SOCKLEN_T", "1")
            .define("HAS_FCNTL", "1")
            .define("HAS_IOCTL", "1")
            .define("HAS_POLL", "1")
            .define("HAS_MSGHDR_FLAGS", "1");
        if target_os == "linux" || target_os == "android" {
            b.define("HAS_GETHOSTBYNAME_R", "1").define("HAS_GETHOSTBYADDR_R", "1");
        }
    }
    if msvc {
        b.flag("/std:c11").flag("/experimental:c11atomics").flag("/wd4100").flag("/wd4232").flag("/wd5105");
    } else {
        b.flag("-std=c11").flag("-Wno-unused-parameter");
    }
    b.warnings(false);
    b.compile("moonlight-common-c");

    if target_os == "windows" {
        println!("cargo:rustc-link-lib=ws2_32");
        println!("cargo:rustc-link-lib=winmm");
        println!("cargo:rustc-link-lib=qwave");
    }

    let bindings = bindgen::Builder::default()
        .clang_args(mobil_sysroot(&target_os))
        .header(mlc.join("src/Limelight.h").to_string_lossy())
        .allowlist_function("Li.*")
        .allowlist_type("_?(STREAM_CONFIGURATION|SERVER_INFORMATION|DECODE_UNIT|LENTRY|DECODER_RENDERER_CALLBACKS|AUDIO_RENDERER_CALLBACKS|CONNECTION_LISTENER_CALLBACKS|OPUS_MULTISTREAM_CONFIGURATION|RTP_AUDIO_STATS|RTP_VIDEO_STATS|SS_HDR_METADATA).*")
        .allowlist_var("(STREAM_CFG|COLORSPACE|COLOR_RANGE|ENCFLG|BUFFER_TYPE|FRAME_TYPE|VIDEO_FORMAT|CAPABILITY|DR|STAGE|ML_ERROR|SCM|BUTTON|KEY_ACTION|MODIFIER|LI_ERR|LI_TOUCH|LI_CTYPE|LI_CCAP|LI_MOTION|CONN_STATUS|AUDIO_CONFIGURATION|A_FLAG|B_FLAG|X_FLAG|Y_FLAG|UP_FLAG|DOWN_FLAG|LEFT_FLAG|RIGHT_FLAG|LB_FLAG|RB_FLAG|PLAY_FLAG|BACK_FLAG|LS_CLK_FLAG|RS_CLK_FLAG|SPECIAL_FLAG|PADDLE|TOUCHPAD_FLAG|MISC_FLAG)_?.*")
        .derive_default(true)
        .layout_tests(false)
        .generate()
        .expect("bindgen Limelight.h");
    bindings
        .write_to_file(PathBuf::from(env::var("OUT_DIR").unwrap()).join("limelight.rs"))
        .unwrap();
}

/// bindgen (libclang) çapraz derlemede sistem başlıklarını hedef SDK'dan alsın.
fn mobil_sysroot(target_os: &str) -> Vec<String> {
    match target_os {
        "android" => {
            let Some(ndk) = ["ANDROID_NDK_HOME", "ANDROID_NDK_ROOT", "NDK_HOME"].iter().find_map(|k| env::var(k).ok()) else {
                return vec![];
            };
            let host = if cfg!(windows) {
                "windows-x86_64"
            } else if cfg!(target_os = "macos") {
                "darwin-x86_64"
            } else {
                "linux-x86_64"
            };
            let sysroot = PathBuf::from(ndk).join("toolchains/llvm/prebuilt").join(host).join("sysroot");
            if sysroot.exists() {
                vec![format!("--sysroot={}", sysroot.display())]
            } else {
                vec![]
            }
        }
        "ios" => {
            let sdk = if env::var("CARGO_CFG_TARGET_ABI").map_or(false, |a| a == "sim")
                || env::var("TARGET").map_or(false, |t| t.ends_with("-sim") || t.starts_with("x86_64"))
            {
                "iphonesimulator"
            } else {
                "iphoneos"
            };
            match std::process::Command::new("xcrun").args(["--sdk", sdk, "--show-sdk-path"]).output() {
                Ok(o) if o.status.success() => {
                    vec!["-isysroot".into(), String::from_utf8_lossy(&o.stdout).trim().to_string()]
                }
                _ => vec![],
            }
        }
        _ => vec![],
    }
}
