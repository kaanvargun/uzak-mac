//! Oyun modu P2P tüneli: iki NAT arasında Moonlight/Apollo trafiği VDS yerine WebRTC
//! DataChannel'dan gider. Sinyal (teklif/cevap/aday) çağıranın doğrulanmış oturumundan taşınır.
//! - "u": sırasız, yeniden göndermesiz; ileti [ofs][yük] (aktarma.rs UDP biçimi, ofs 9/10/11).
//! - "t<ofs>": her TCP bağlantısı için sıralı, güvenilir kanal (ofs -5/0/21).
//! İstemci 127.0.0.1'de VDS bloğunun aynısını açar (TCP B-5/B/B+21, UDP B+9/10/11), böylece
//! Moonlight'a `kaydirma = B - apollo_taban` ile VDS aktarmasıyla aynı yoldan bağlanılır.
use bytes::Bytes;
use std::{
    net::{IpAddr, SocketAddr},
    sync::{
        atomic::{AtomicU64, Ordering},
        Arc, Mutex, OnceLock,
    },
    time::{Duration, Instant},
};
use tokio::{
    io::{AsyncReadExt, AsyncWriteExt},
    net::{TcpListener, TcpStream, UdpSocket},
    sync::{mpsc, watch},
};
use webrtc::{
    api::{setting_engine::SettingEngine, APIBuilder, API},
    data::data_channel::DataChannel,
    data_channel::{data_channel_init::RTCDataChannelInit, RTCDataChannel},
    ice::mdns::MulticastDnsMode,
    ice_transport::{ice_candidate::RTCIceCandidateInit, ice_server::RTCIceServer},
    peer_connection::{
        configuration::RTCConfiguration, peer_connection_state::RTCPeerConnectionState,
        sdp::session_description::RTCSessionDescription, RTCPeerConnection,
    },
};

pub const UDP_OFS: [u8; 3] = [9, 10, 11];
pub const TCP_OFS: [i32; 3] = [-5, 0, 21];
const STUN: [&str; 2] = ["stun:stun.cloudflare.com:3478", "stun:stun.l.google.com:19302"];
/// Video kanalında bekleyen bu kadar baytı aşınca paket atılır (beklemek gecikme demek).
const UDP_TAMPON_SINIRI: usize = 2 * 1024 * 1024;
const TCP_PARCA: usize = 16 * 1024;
const BOSTA_KAPAT: Duration = Duration::from_secs(60);

#[derive(Debug, Clone)]
pub enum Sinyal {
    Teklif(String),
    Cevap(String),
    Aday(String),
    Hata(String),
}

pub type SinyalTx = mpsc::UnboundedSender<Sinyal>;
pub type SinyalRx = mpsc::UnboundedReceiver<Sinyal>;
pub type Gonder = Arc<dyn Fn(Sinyal) + Send + Sync>;

pub fn kanal() -> (SinyalTx, SinyalRx) {
    mpsc::unbounded_channel()
}

/// Tünelin kendi uzun ömürlü çalışma zamanı: pc'nin soketleri/görevleri çağıranın
/// (kısa ömürlü olabilecek) görevlerine bağlanmasın.
fn rt() -> Result<&'static tokio::runtime::Runtime, String> {
    static RT: OnceLock<Option<tokio::runtime::Runtime>> = OnceLock::new();
    RT.get_or_init(|| {
        tokio::runtime::Builder::new_multi_thread()
            .worker_threads(2)
            .thread_name("oyun-tunel")
            .enable_all()
            .build()
            .map_err(|e| log::warn!("oyun tunel calisma zamani kurulamadi: {e}"))
            .ok()
    })
    .as_ref()
    .ok_or_else(|| "oyun tunel calisma zamani yok".to_owned())
}

fn api(tikanmasiz: bool) -> API {
    let mut s = SettingEngine::default();
    s.detach_data_channels();
    s.set_ice_multicast_dns_mode(MulticastDnsMode::Disabled);
    s.set_ip_filter(Box::new(|ip: IpAddr| match ip {
        IpAddr::V6(v6) => v6.segments()[0] & 0xffc0 != 0xfe80,
        IpAddr::V4(_) => true,
    }));
    // Süreç geneli; hbb_common da her bağlantıda aynı ayardan (allow-webrtc-congestion-control) yazar.
    webrtc::sctp::association::set_no_congestion_control(tikanmasiz);
    APIBuilder::new().with_setting_engine(s).build()
}

/// Yalnız STUN: video hiçbir zaman TURN kotasına binmesin.
fn yapilandirma() -> RTCConfiguration {
    RTCConfiguration {
        ice_servers: vec![RTCIceServer {
            urls: STUN.iter().map(|s| s.to_string()).collect(),
            ..Default::default()
        }],
        ..Default::default()
    }
}

fn hata(e: impl std::fmt::Display) -> String {
    e.to_string()
}

/// Kapanış işareti + boşta sayacı; kopyaları tüm döngülere gider.
#[derive(Clone)]
struct Durum {
    kapat_tx: Arc<watch::Sender<bool>>,
    son: Arc<AtomicU64>,
    baslangic: Instant,
    atilan: Arc<AtomicU64>,
    en_buyuk: Arc<AtomicU64>,
}

impl Durum {
    fn yeni() -> Self {
        Self { kapat_tx: Arc::new(watch::channel(false).0), son: Default::default(), baslangic: Instant::now(), atilan: Default::default(), en_buyuk: Default::default() }
    }
    fn kapat(&self) {
        self.kapat_tx.send_replace(true);
    }
    fn kapali(&self) -> bool {
        *self.kapat_tx.borrow()
    }
    fn izle(&self) -> watch::Receiver<bool> {
        self.kapat_tx.subscribe()
    }
    fn etkin(&self) {
        self.son.store(self.baslangic.elapsed().as_secs(), Ordering::Relaxed);
    }
}

async fn kapanana_kadar(mut rx: watch::Receiver<bool>) {
    while !*rx.borrow() {
        if rx.changed().await.is_err() {
            return;
        }
    }
}

/// pc başarısız olunca, boşta kalınca ya da `kapat` gelince her şeyi kapatır.
fn bekci(pc: Arc<RTCPeerConnection>, d: Durum, ad: &'static str) {
    {
        let d = d.clone();
        pc.on_peer_connection_state_change(Box::new(move |s| {
            if matches!(s, RTCPeerConnectionState::Failed | RTCPeerConnectionState::Closed) {
                log::info!("oyun tunel ({ad}): baglanti {s}");
                d.kapat();
            }
            Box::pin(async {})
        }));
    }
    tokio::spawn(async move {
        let rx = d.izle();
        loop {
            tokio::select! {
                _ = kapanana_kadar(rx.clone()) => break,
                _ = tokio::time::sleep(Duration::from_secs(5)) => {
                    let n = d.atilan.swap(0, Ordering::Relaxed);
                    if n > 0 {
                        log::info!("oyun tunel ({ad}): tampon dolu, 5 sn'de {n} paket atildi");
                    }
                    let bos = d.baslangic.elapsed().as_secs().saturating_sub(d.son.load(Ordering::Relaxed));
                    if bos >= BOSTA_KAPAT.as_secs() {
                        log::info!("oyun tunel ({ad}): {bos} sn trafik yok, kapatiliyor");
                        d.kapat();
                        break;
                    }
                }
            }
        }
        pc.close().await.ok();
        log::info!("oyun tunel ({ad}) kapandi, en buyuk udp paketi {} B", d.en_buyuk.load(Ordering::Relaxed));
    });
}

fn aday_ilet(pc: &RTCPeerConnection, gonder: Gonder) {
    pc.on_ice_candidate(Box::new(move |c| {
        let gonder = gonder.clone();
        Box::pin(async move {
            let Some(c) = c else { return };
            match c.to_json().map(|j| serde_json::to_string(&j)) {
                Ok(Ok(s)) => gonder(Sinyal::Aday(s)),
                _ => log::debug!("oyun tunel: aday cevrilemedi"),
            }
        })
    }));
}

async fn aday_ekle(pc: &RTCPeerConnection, json: &str) {
    match serde_json::from_str::<RTCIceCandidateInit>(json) {
        Ok(a) => {
            if let Err(e) = pc.add_ice_candidate(a).await {
                log::debug!("oyun tunel: aday eklenemedi: {e}");
            }
        }
        Err(e) => log::debug!("oyun tunel: aday bozuk: {e}"),
    }
}

/// Ayrık (detach) kanal; detach `on_open` içinde çağrılmalı (yoksa webrtc her kanal için uyarır).
async fn acilinca(dc: &Arc<RTCDataChannel>, sure: Duration) -> Result<Arc<DataChannel>, String> {
    let (tx, mut rx) = mpsc::channel::<Result<Arc<DataChannel>, String>>(1);
    let zayif = Arc::downgrade(dc);
    dc.on_open(Box::new(move || {
        let (tx, zayif) = (tx.clone(), zayif.clone());
        Box::pin(async move {
            let r = match zayif.upgrade() {
                Some(dc) => dc.detach().await.map_err(hata),
                None => Err("kanal yok".to_owned()),
            };
            tx.try_send(r).ok();
        })
    }));
    tokio::time::timeout(sure, rx.recv())
        .await
        .map_err(|_| "kanal acilmadi".to_owned())?
        .ok_or_else(|| "kanal kapandi".to_owned())?
}

fn udp_soketi(adres: SocketAddr) -> std::io::Result<UdpSocket> {
    let s = std::net::UdpSocket::bind(adres)?;
    let r = socket2::SockRef::from(&s);
    r.set_recv_buffer_size(4 << 20).ok();
    r.set_send_buffer_size(4 << 20).ok();
    s.set_nonblocking(true)?;
    UdpSocket::from_std(s)
}

/// Video/ses/kontrol: yerel UDP -> "u" kanalı. Tampon doluysa atılır (gecikmeyi büyütmez).
fn udp_gonderici(sock: Arc<UdpSocket>, ofs: u8, u: Arc<DataChannel>, d: Durum, kaynak: Option<Arc<Mutex<Option<SocketAddr>>>>) {
    tokio::spawn(async move {
        let mut buf = vec![0u8; 2048];
        buf[0] = ofs;
        let rx = d.izle();
        loop {
            let r = tokio::select! {
                _ = kapanana_kadar(rx.clone()) => break,
                r = sock.recv_from(&mut buf[1..]) => r,
            };
            let (n, from) = match r {
                Ok(x) => x,
                Err(e) if e.kind() == std::io::ErrorKind::ConnectionReset => continue,
                Err(_) => break,
            };
            if let Some(k) = &kaynak {
                *k.lock().unwrap() = Some(from);
            }
            d.etkin();
            d.en_buyuk.fetch_max(n as u64, Ordering::Relaxed);
            if u.buffered_amount() > UDP_TAMPON_SINIRI {
                d.atilan.fetch_add(1, Ordering::Relaxed);
                continue;
            }
            if u.write(&Bytes::copy_from_slice(&buf[..n + 1])).await.is_err() {
                break;
            }
        }
    });
}

/// "u" kanalı -> yerel UDP. `hedef`: istemcide Moonlight'ın son kaynak adresi (host'ta soket bağlı).
fn udp_alici(u: Arc<DataChannel>, soketler: Vec<(Arc<UdpSocket>, Option<Arc<Mutex<Option<SocketAddr>>>>)>, d: Durum) {
    tokio::spawn(async move {
        let mut buf = vec![0u8; 65536];
        let rx = d.izle();
        loop {
            let r = tokio::select! {
                _ = kapanana_kadar(rx.clone()) => break,
                r = u.read(&mut buf) => r,
            };
            let n = match r {
                Ok(n) if n > 0 => n,
                _ => break,
            };
            if n < 2 {
                continue;
            }
            let Some(i) = UDP_OFS.iter().position(|x| *x == buf[0]) else { continue };
            d.etkin();
            let (sock, hedef) = &soketler[i];
            match hedef {
                Some(h) => {
                    let h = *h.lock().unwrap();
                    if let Some(h) = h {
                        sock.send_to(&buf[1..n], h).await.ok();
                    }
                }
                None => {
                    sock.send(&buf[1..n]).await.ok();
                }
            }
        }
        d.kapat();
    });
}

async fn tcp_kopru(tcp: TcpStream, dc: Arc<DataChannel>, d: Durum) {
    tcp.set_nodelay(true).ok();
    let (mut r, mut w) = tcp.into_split();
    let yazan = {
        let (dc, d) = (dc.clone(), d.clone());
        tokio::spawn(async move {
            let mut b = vec![0u8; TCP_PARCA];
            loop {
                match r.read(&mut b).await {
                    Ok(n) if n > 0 => {
                        d.etkin();
                        if dc.write(&Bytes::copy_from_slice(&b[..n])).await.is_err() {
                            break;
                        }
                    }
                    _ => break,
                }
            }
            dc.close().await.ok();
        })
    };
    let mut b = vec![0u8; 65536];
    let rx = d.izle();
    loop {
        let r = tokio::select! {
            _ = kapanana_kadar(rx.clone()) => break,
            r = dc.read(&mut b) => r,
        };
        match r {
            Ok(n) if n > 0 => {
                d.etkin();
                if w.write_all(&b[..n]).await.is_err() {
                    break;
                }
            }
            _ => break,
        }
    }
    w.shutdown().await.ok();
    yazan.abort();
    dc.close().await.ok();
}

/// İstemci tarafında kurulu tünel; düşürülünce kapanır.
pub struct Istemci {
    pub taban: u16,
    d: Durum,
}

impl Istemci {
    pub fn kapat(&self) {
        self.d.kapat();
    }
    pub fn kapali(&self) -> bool {
        self.d.kapali()
    }
}

impl Drop for Istemci {
    fn drop(&mut self) {
        self.d.kapat();
    }
}

/// Engelleyici (std iş parçacığından çağrılır). Teklif yollar, cevabı `al`dan bekler; `sure`
/// içinde "u" kanalı açılmazsa hata döner (çağıran VDS'e düşer).
pub fn istemci_kur(gonder: Gonder, al: SinyalRx, tikanmasiz: bool, sure: Duration) -> Result<Istemci, String> {
    let rt = rt()?;
    let d = Durum::yeni();
    let pc = rt.block_on(async { api(tikanmasiz).new_peer_connection(yapilandirma()).await }).map_err(hata)?;
    let pc = Arc::new(pc);
    let sonuc = rt.block_on(async { tokio::time::timeout(sure, istemci_ic(pc.clone(), gonder, al, d.clone())).await });
    let sonuc = match sonuc {
        Ok(r) => r,
        Err(_) => Err("zaman asimi".to_owned()),
    };
    if sonuc.is_err() {
        d.kapat();
        let pc2 = pc.clone();
        rt.spawn(async move { pc2.close().await.ok() });
    }
    let taban = sonuc?;
    let _g = rt.enter();
    bekci(pc, d.clone(), "istemci");
    Ok(Istemci { taban, d })
}

async fn istemci_ic(pc: Arc<RTCPeerConnection>, gonder: Gonder, mut al: SinyalRx, d: Durum) -> Result<u16, String> {
    let u = pc
        .create_data_channel(
            "u",
            Some(RTCDataChannelInit { ordered: Some(false), max_retransmits: Some(0), ..Default::default() }),
        )
        .await
        .map_err(hata)?;
    aday_ilet(&pc, gonder.clone());
    let teklif = pc.create_offer(None).await.map_err(hata)?;
    pc.set_local_description(teklif.clone()).await.map_err(hata)?;
    gonder(Sinyal::Teklif(serde_json::to_string(&teklif).map_err(hata)?));
    let acik = {
        let u = u.clone();
        tokio::spawn(async move { acilinca(&u, Duration::from_secs(60)).await })
    };
    // Cevap gelene kadar adaylar biriktirilir; sonra kanal açılana kadar eklenir.
    let mut bekleyen = Vec::new();
    loop {
        match al.recv().await.ok_or("sinyal kanali kapandi")? {
            Sinyal::Cevap(c) => {
                let c: RTCSessionDescription = serde_json::from_str(&c).map_err(hata)?;
                pc.set_remote_description(c).await.map_err(hata)?;
                break;
            }
            Sinyal::Aday(a) => bekleyen.push(a),
            Sinyal::Hata(h) => return Err(format!("host: {h}")),
            Sinyal::Teklif(_) => {}
        }
    }
    for a in bekleyen {
        aday_ekle(&pc, &a).await;
    }
    {
        let pc = pc.clone();
        let rx = d.izle();
        tokio::spawn(async move {
            loop {
                let s = tokio::select! {
                    _ = kapanana_kadar(rx.clone()) => break,
                    s = al.recv() => s,
                };
                match s {
                    Some(Sinyal::Aday(a)) => aday_ekle(&pc, &a).await,
                    Some(_) => {}
                    None => break,
                }
            }
        });
    }
    let u = acik.await.map_err(hata)??;
    let taban = yerel_blok().await?;
    let (dinleyiciler, udp) = taban.1;
    let taban = taban.0;
    let mut soketler = Vec::new();
    for (sock, ofs) in udp.into_iter().zip(UDP_OFS) {
        let sock = Arc::new(sock);
        let kaynak = Arc::new(Mutex::new(None));
        udp_gonderici(sock.clone(), ofs, u.clone(), d.clone(), Some(kaynak.clone()));
        soketler.push((sock, Some(kaynak)));
    }
    udp_alici(u, soketler, d.clone());
    for (l, ofs) in dinleyiciler.into_iter().zip(TCP_OFS) {
        let (pc, d) = (pc.clone(), d.clone());
        tokio::spawn(async move {
            let rx = d.izle();
            loop {
                let r = tokio::select! {
                    _ = kapanana_kadar(rx.clone()) => break,
                    r = l.accept() => r,
                };
                let Ok((tcp, _)) = r else { break };
                let (pc, d) = (pc.clone(), d.clone());
                tokio::spawn(async move {
                    let dc = match pc.create_data_channel(&format!("t{ofs}"), None).await {
                        Ok(dc) => dc,
                        Err(e) => return log::debug!("oyun tunel: tcp kanali acilamadi: {e}"),
                    };
                    match acilinca(&dc, Duration::from_secs(5)).await {
                        Ok(dc) => tcp_kopru(tcp, dc, d).await,
                        Err(e) => log::debug!("oyun tunel: tcp kanali: {e}"),
                    }
                });
            }
        });
    }
    d.etkin();
    log::info!("oyun tunel (istemci) acildi: yerel taban {taban}");
    Ok(taban)
}

type Blok = (u16, (Vec<TcpListener>, Vec<UdpSocket>));

/// 127.0.0.1'de Apollo düzeninde boş bir port bloğu (TCP B-5/B/B+21, UDP B+9/10/11).
async fn yerel_blok() -> Result<Blok, String> {
    'dene: for _ in 0..50 {
        let b: u16 = rand::random::<u16>() % 20000 + 20000;
        let mut tcp = Vec::new();
        for ofs in TCP_OFS {
            match TcpListener::bind(("127.0.0.1", (b as i32 + ofs) as u16)).await {
                Ok(l) => tcp.push(l),
                Err(_) => continue 'dene,
            }
        }
        let mut udp = Vec::new();
        for ofs in UDP_OFS {
            match udp_soketi(SocketAddr::from(([127, 0, 0, 1], b + ofs as u16))) {
                Ok(s) => udp.push(s),
                Err(_) => continue 'dene,
            }
        }
        return Ok((b, (tcp, udp)));
    }
    Err("yerel port blogu bulunamadi".into())
}

/// Host: istemcinin teklifine cevap verir, kanallardan gelenleri 127.0.0.1'deki Apollo'ya iletir.
/// Dönen kanala istemcinin ICE adayları yazılır. Engellemez (kendi çalışma zamanında yürür).
pub fn host_kur(teklif: String, gonder: Gonder, apollo_taban: u16, tikanmasiz: bool) -> Result<SinyalTx, String> {
    let rt = rt()?;
    let (tx, rx) = kanal();
    rt.spawn(async move {
        if let Err(e) = host_ic(teklif, gonder.clone(), rx, apollo_taban, tikanmasiz).await {
            log::warn!("oyun tunel (host): {e}");
            gonder(Sinyal::Hata(e));
        }
    });
    Ok(tx)
}

async fn host_ic(teklif: String, gonder: Gonder, mut al: SinyalRx, apollo_taban: u16, tikanmasiz: bool) -> Result<(), String> {
    let teklif: RTCSessionDescription = serde_json::from_str(&teklif).map_err(hata)?;
    let pc = Arc::new(api(tikanmasiz).new_peer_connection(yapilandirma()).await.map_err(hata)?);
    let d = Durum::yeni();
    d.etkin();
    aday_ilet(&pc, gonder.clone());
    {
        let d = d.clone();
        pc.on_data_channel(Box::new(move |dc: Arc<RTCDataChannel>| {
            let d = d.clone();
            Box::pin(async move { tokio::spawn(host_kanal(dc, d, apollo_taban)); })
        }));
    }
    pc.set_remote_description(teklif).await.map_err(hata)?;
    let cevap = pc.create_answer(None).await.map_err(hata)?;
    pc.set_local_description(cevap.clone()).await.map_err(hata)?;
    gonder(Sinyal::Cevap(serde_json::to_string(&cevap).map_err(hata)?));
    bekci(pc.clone(), d.clone(), "host");
    let rx = d.izle();
    loop {
        let s = tokio::select! {
            _ = kapanana_kadar(rx.clone()) => break,
            s = al.recv() => s,
        };
        match s {
            Some(Sinyal::Aday(a)) => aday_ekle(&pc, &a).await,
            Some(_) => {}
            None => break,
        }
    }
    Ok(())
}

async fn host_kanal(dc: Arc<RTCDataChannel>, d: Durum, apollo_taban: u16) {
    let etiket = dc.label().to_owned();
    // Etiket uzaktan gelir: yalnız Apollo'nun portları (aktarma.rs ile aynı beyaz liste).
    let tcp_ofs = etiket.strip_prefix('t').and_then(|s| s.parse::<i32>().ok()).filter(|o| TCP_OFS.contains(o));
    if etiket != "u" && tcp_ofs.is_none() {
        log::warn!("oyun tunel (host): bilinmeyen kanal {etiket}");
        dc.close().await.ok();
        return;
    }
    let ayrik = match acilinca(&dc, Duration::from_secs(10)).await {
        Ok(a) => a,
        Err(e) => return log::debug!("oyun tunel (host): {etiket}: {e}"),
    };
    if let Some(ofs) = tcp_ofs {
        let port = (apollo_taban as i32 + ofs) as u16;
        match tokio::time::timeout(Duration::from_secs(3), TcpStream::connect(("127.0.0.1", port))).await {
            Ok(Ok(tcp)) => tcp_kopru(tcp, ayrik, d).await,
            _ => {
                log::debug!("oyun tunel (host): apollo {port} baglanilamadi");
                ayrik.close().await.ok();
            }
        }
        return;
    }
    let mut soketler = Vec::new();
    for ofs in UDP_OFS {
        let s = match udp_soketi(SocketAddr::from(([127, 0, 0, 1], 0))) {
            Ok(s) => s,
            Err(e) => return log::warn!("oyun tunel (host): udp: {e}"),
        };
        if let Err(e) = s.connect(("127.0.0.1", apollo_taban + ofs as u16)).await {
            return log::warn!("oyun tunel (host): udp: {e}");
        }
        let s = Arc::new(s);
        udp_gonderici(s.clone(), ofs, ayrik.clone(), d.clone(), None);
        soketler.push((s, None));
    }
    udp_alici(ayrik, soketler, d);
    log::info!("oyun tunel (host): video kanali acildi, apollo taban {apollo_taban}");
}
