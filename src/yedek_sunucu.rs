// Uzak: VDS (hbbs/hbbr) ulaşılamazsa ev PC'sindeki yedeğe (Cloudflare Tunnel, WebSocket) geçer,
// VDS geri gelince döner. Tünel UDP taşımadığı için yedekte bağlantılar WebSocket aktarmasıyla gider.
use hbb_common::{
    config::Config,
    log,
    tokio::{
        self,
        net::TcpStream,
        time::{sleep, timeout, Duration},
    },
};

const ANA: &str = "id.vargun.net:21116";
const YEDEK: &str = "yedek.vargun.net";
const API: &str = "https://api.vargun.net";
const ESIK: u32 = 3;

pub fn baslat() {
    tokio::spawn(izle());
}

/// iOS: rendezvous_mediator çalışmaz (istemci yalnız). Ana sunucu düşerse istemci de yedeğe geçsin.
#[allow(dead_code)]
pub fn baslat_ayri() {
    std::thread::spawn(|| {
        if let Ok(rt) = tokio::runtime::Builder::new_current_thread().enable_all().build() {
            rt.block_on(izle());
        }
    });
}

async fn ulasilir(adres: &str) -> bool {
    if adres == ANA && std::env::var("UZAK_YEDEK_TEST").is_ok() {
        return false;
    }
    matches!(
        timeout(Duration::from_secs(4), TcpStream::connect(adres)).await,
        Ok(Ok(_))
    )
}

fn yedekte() -> bool {
    Config::get_option("custom-rendezvous-server") == YEDEK
}

fn gec(yedege: bool) {
    let deger = if yedege { YEDEK } else { "" };
    log::info!("Uzak sunucu: {}", if yedege { "yedege geçildi" } else { "VDS'e dönüldü" });
    // Özel sunucu varken API adresi ondan türetilir; hesaplar Cloudflare'de kaldığı için sabitlenir.
    // https olması WebSocket'in wss kullanmasını da sağlar.
    Config::set_option("api-server".to_owned(), API.to_owned());
    Config::set_option("custom-rendezvous-server".to_owned(), deger.to_owned());
    Config::set_option("relay-server".to_owned(), deger.to_owned());
    Config::set_option(
        "allow-websocket".to_owned(),
        if yedege { "Y" } else { "" }.to_owned(),
    );
    #[cfg(not(target_os = "ios"))]
    crate::RendezvousMediator::restart();
}

async fn izle() {
    let (mut hata, mut basari) = (0u32, 0u32);
    loop {
        if ulasilir(ANA).await {
            basari += 1;
            hata = 0;
        } else {
            hata += 1;
            basari = 0;
        }
        if !yedekte() && hata >= ESIK && ulasilir(&format!("{YEDEK}:443")).await {
            gec(true);
        } else if yedekte() && basari >= ESIK {
            gec(false);
        }
        sleep(Duration::from_secs(20)).await;
    }
}
