//! Uzak: masaüstü istemcide WebRTC P2P. VDS'teki OSS hbbs WebRTC sinyalini taşımadığı için teklif,
//! cevap ve adaylar giriş yapılmış relay oturumunun içinden (Misc 902) gider. DataChannel açılınca
//! üzerinde sessizce ikinci bir oturum kurulur, io_loop akışı ona geçer, relay kapanır. Her hata
//! (ICE, zaman aşımı, eski host, onay isteyen giriş) oturumu relay'de bırakır; arayüze bir şey çıkmaz.
use super::LoginConfigHandler;
use base::message_proto::{login_response, message, Message, Misc, PublicKey, UzakWebrtc};
use hbb_common::{
    anyhow::{anyhow, bail},
    bytes::BytesMut,
    config::{LocalConfig, CONNECT_TIMEOUT},
    log,
    protobuf::Message as _,
    sha2::{Digest, Sha256},
    sodiumoxide::crypto::sign,
    tokio::{
        self,
        sync::{mpsc, oneshot},
        time::{timeout_at, Instant},
    },
    webrtc::WebRTCStream,
    ResultType, Stream,
};
use std::{
    sync::{Arc, RwLock},
    time::Duration,
};

const SURE: Duration = Duration::from_secs(20);

pub struct Deneme {
    gelen: mpsc::UnboundedSender<UzakWebrtc>,
    giden: mpsc::UnboundedReceiver<Message>,
    hazir: oneshot::Receiver<Stream>,
}

pub enum Olay {
    Giden(Message),
    Hazir(Stream),
    Bitti,
}

/// Varsayılan KAPALI: gerçek ağda doğrulanana dek. 2026-12-05 kopmalarının (fps düşüşü, 30+ sn'de
/// "Reset by the peer") nedeni `oku`daki yutulan TestDelay idi. Açmak için "uzak-p2p" = "Y".
pub fn acik() -> bool {
    let o = LocalConfig::get_option("uzak-p2p");
    // Telefon/tablet: web istemcisiyle aynı WebRTC yolu (TURN dahil) varsayılan AÇIK; "N" kapatır.
    if cfg!(any(target_os = "android", target_os = "ios")) {
        return o != "N";
    }
    o == "Y"
}

pub fn baslat(lc: Arc<RwLock<LoginConfigHandler>>, pk: Vec<u8>) -> Deneme {
    let (gelen_tx, gelen_rx) = mpsc::unbounded_channel();
    let (giden_tx, giden_rx) = mpsc::unbounded_channel();
    let (hazir_tx, hazir_rx) = oneshot::channel();
    tokio::spawn(async move {
        let rtc = match WebRTCStream::new("", false, CONNECT_TIMEOUT).await {
            Ok(rtc) => rtc,
            Err(err) => {
                log::info!("uzak p2p: teklif kurulamadı: {}", err);
                return;
            }
        };
        match kur(&rtc, &lc, &pk, gelen_rx, giden_tx).await {
            Ok(stream) => {
                log::info!("uzak p2p: DataChannel oturumu hazır");
                if let Err(stream) = hazir_tx.send(stream) {
                    drop(stream);
                    rtc.close().await;
                }
            }
            Err(err) => {
                log::info!("uzak p2p: relay'de kalındı: {}", err);
                rtc.close().await;
            }
        }
    });
    Deneme {
        gelen: gelen_tx,
        giden: giden_rx,
        hazir: hazir_rx,
    }
}

/// Relay oturumundan gelen Misc 902.
pub fn gelen(deneme: &Option<Deneme>, w: UzakWebrtc) {
    if let Some(d) = deneme {
        d.gelen.send(w).ok();
    }
}

pub async fn bekle(deneme: &mut Option<Deneme>) -> Olay {
    let Some(d) = deneme.as_mut() else {
        return std::future::pending().await;
    };
    tokio::select! {
        Some(m) = d.giden.recv() => Olay::Giden(m),
        r = &mut d.hazir => match r {
            Ok(s) => Olay::Hazir(s),
            Err(_) => Olay::Bitti,
        },
    }
}

fn mesaj(w: UzakWebrtc) -> Message {
    let mut misc = Misc::new();
    misc.set_uzak_webrtc(w);
    let mut msg = Message::new();
    msg.set_misc(misc);
    msg
}

async fn kur(
    rtc: &WebRTCStream,
    lc: &Arc<RwLock<LoginConfigHandler>>,
    pk: &[u8],
    mut gelen: mpsc::UnboundedReceiver<UzakWebrtc>,
    giden: mpsc::UnboundedSender<Message>,
) -> ResultType<Stream> {
    let sign_pk = if pk.is_empty() {
        None
    } else {
        Some(sign::PublicKey::from_slice(pk).ok_or_else(|| anyhow!("geçersiz host anahtarı"))?)
    };
    let sinir = Instant::now() + SURE;
    giden.send(mesaj(UzakWebrtc {
        teklif: rtc.local_endpoint().to_owned(),
        ..Default::default()
    }))?;
    if let Some(mut yerel) = rtc.take_local_ice_rx() {
        let giden = giden.clone();
        tokio::spawn(async move {
            while let Some(aday) = yerel.recv().await {
                if giden
                    .send(mesaj(UzakWebrtc {
                        aday,
                        ..Default::default()
                    }))
                    .is_err()
                {
                    break;
                }
            }
        });
    }
    let mut bekleyen = Vec::new();
    let devir;
    loop {
        let w = timeout_at(sinir, gelen.recv())
            .await
            .map_err(|_| anyhow!("cevap gelmedi"))?
            .ok_or_else(|| anyhow!("oturum kapandı"))?;
        if !w.hata.is_empty() {
            bail!("host: {}", w.hata);
        }
        if !w.cevap.is_empty() {
            rtc.set_remote_endpoint(&w.cevap).await?;
            devir = w.devir;
            break;
        }
        if !w.aday.is_empty() {
            bekleyen.push(w.aday);
        }
    }
    for aday in bekleyen {
        rtc.add_remote_ice_candidate(&aday).await.ok();
    }
    let uzak = rtc.clone();
    tokio::spawn(async move {
        while let Some(w) = gelen.recv().await {
            if !w.aday.is_empty() {
                uzak.add_remote_ice_candidate(&w.aday).await.ok();
            }
        }
    });
    let mut bekleyen_rtc = rtc.clone();
    let kalan = sinir.saturating_duration_since(Instant::now()).as_millis() as u64;
    bekleyen_rtc.wait_connected(kalan.max(1)).await?;
    if rtc.is_relayed().await != Some(false) {
        bail!("doğrudan yol yok (TURN/bilinmiyor)");
    }
    let mut stream = Stream::WebRTC(rtc.clone());
    match &sign_pk {
        Some(sign_pk) => el_sikis(&mut stream, sign_pk, lc, sinir).await?,
        None => el_sikis_anahtarsiz(&mut stream, lc, sinir).await?,
    }
    giris(&mut stream, lc, &devir, sinir).await?;
    Ok(stream)
}

async fn oku(stream: &mut Stream, sinir: Instant) -> ResultType<Message> {
    loop {
        let bytes: BytesMut = timeout_at(sinir, stream.next())
            .await
            .map_err(|_| anyhow!("zaman aşımı"))?
            .ok_or_else(|| anyhow!("bağlantı kapandı"))??;
        let msg = Message::parse_from_bytes(&bytes)?;
        // Host ilk TestDelay'i girişten önce yollar ve cevabı gelene dek yenisini yollamaz: burada
        // yutulursa gecikme ölçümü sonsuza büyür (fps düşer) ve boştaki oturum 30 sn'de "Timeout" ile kesilir.
        match msg.union {
            Some(message::Union::TestDelay(t)) => super::handle_test_delay(t, stream).await,
            _ => return Ok(msg),
        }
    }
}

/// Client::secure_connection'ın WebRTC kolu; host anahtarı relay oturumunda doğrulanmış olandır.
async fn el_sikis(
    stream: &mut Stream,
    sign_pk: &sign::PublicKey,
    lc: &Arc<RwLock<LoginConfigHandler>>,
    sinir: Instant,
) -> ResultType<()> {
    let Some(message::Union::SignedId(si)) = oku(stream, sinir).await?.union else {
        bail!("beklenmeyen el sıkışma mesajı");
    };
    let (id, their_pk_b, signed_fp, kx_version) =
        crate::common::decode_id_pk_dtls(&si.id, sign_pk)?;
    if id != lc.read().unwrap().id {
        bail!("kimlik uyuşmuyor");
    }
    let actual_fp = stream
        .dtls_fingerprint(false)
        .await
        .ok_or_else(|| anyhow!("DTLS parmak izi yok"))?;
    if !crate::common::dtls_fingerprint_bound(&signed_fp, &actual_fp) {
        bail!("DTLS parmak izi kimliğe bağlı değil");
    }
    let (asymmetric_value, symmetric_value, key) =
        crate::common::create_symmetric_key_msg(their_pk_b);
    let mut msg = Message::new();
    msg.set_public_key(PublicKey {
        asymmetric_value: asymmetric_value.clone(),
        symmetric_value,
        kx_version: 0,
        ..Default::default()
    });
    timeout_at(sinir, stream.send(&msg))
        .await
        .map_err(|_| anyhow!("zaman aşımı"))??;
    stream.set_negotiated_key(
        key,
        true,
        &hbb_common::tcp::KxTranscript {
            initiator_pk: &asymmetric_value,
            responder_pk: &their_pk_b,
            advertised: kx_version,
            picked: 0,
        },
    )?;
    Ok(())
}

/// Relay oturumu güvensizken (hbbs imzalı anahtar vermiyor): imza doğrulanamaz ama host'un imzaladığı
/// DTLS parmak izi kanalınkiyle eşleşmeli. Uygulama katmanı şifresi yok (Client::secure_connection'ın
/// anahtarsız yolu gibi boş mesaj); kanal DTLS ile şifreli, relay'den daha güvenli değilse de geride değil.
async fn el_sikis_anahtarsiz(
    stream: &mut Stream,
    lc: &Arc<RwLock<LoginConfigHandler>>,
    sinir: Instant,
) -> ResultType<()> {
    use hbb_common::rendezvous_proto::IdPk;
    let Some(message::Union::SignedId(si)) = oku(stream, sinir).await?.union else {
        bail!("beklenmeyen el sıkışma mesajı");
    };
    let govde = si
        .id
        .get(sign::SIGNATUREBYTES..)
        .ok_or_else(|| anyhow!("kısa kimlik"))?;
    let idpk = IdPk::parse_from_bytes(govde)?;
    if idpk.id != lc.read().unwrap().id {
        bail!("kimlik uyuşmuyor");
    }
    let actual_fp = stream
        .dtls_fingerprint(false)
        .await
        .ok_or_else(|| anyhow!("DTLS parmak izi yok"))?;
    if !crate::common::dtls_fingerprint_bound(&idpk.dtls_fingerprint, &actual_fp) {
        bail!("DTLS parmak izi kimliğe bağlı değil");
    }
    timeout_at(sinir, stream.send(&Message::new()))
        .await
        .map_err(|_| anyhow!("zaman aşımı"))??;
    Ok(())
}

/// Kayıtlı şifre özeti ya da yeni hesap bileti ile sessiz giriş; LoginResponse'ta durur, sonrasını
/// io_loop okur.
async fn giris(
    stream: &mut Stream,
    lc: &Arc<RwLock<LoginConfigHandler>>,
    devir: &str,
    sinir: Instant,
) -> ResultType<()> {
    let hash = loop {
        if let Some(message::Union::Hash(hash)) = oku(stream, sinir).await?.union {
            break hash;
        }
    };
    let (sifre, id, baska_sunucu, onay) = {
        let lc = lc.read().unwrap();
        (
            lc.password.clone(),
            lc.id.clone(),
            lc.other_server.is_some(),
            lc.skips_saved_password(),
        )
    };
    // Host relay oturumunda devir anahtarı verdiyse (yeni host) onunla girilir: onay/şifre gerekmez.
    if onay && devir.is_empty() {
        bail!("onaylı giriş");
    }
    let sifre: Vec<u8> = if sifre.is_empty() {
        Vec::new()
    } else {
        let mut hasher = Sha256::new();
        hasher.update(&sifre);
        hasher.update(&hash.challenge);
        hasher.finalize()[..].into()
    };
    let bilet = if !devir.is_empty() {
        format!("devir:{}", devir)
    } else if baska_sunucu {
        String::new()
    } else {
        crate::uzak_hesap::bilet_al(&id, &hash.challenge)
            .await
            .unwrap_or_default()
    };
    if sifre.is_empty() && bilet.is_empty() {
        bail!("sessiz giriş için kimlik yok");
    }
    let mut msg = lc
        .read()
        .unwrap()
        .create_login_msg(String::new(), String::new(), sifre);
    if let Some(message::Union::LoginRequest(ref mut lr)) = msg.union {
        lr.uzak_bilet = bilet;
    }
    timeout_at(sinir, stream.send(&msg))
        .await
        .map_err(|_| anyhow!("zaman aşımı"))??;
    loop {
        if let Some(message::Union::LoginResponse(lr)) = oku(stream, sinir).await?.union {
            match lr.union {
                Some(login_response::Union::PeerInfo(_)) => return Ok(()),
                Some(login_response::Union::Error(err)) => bail!("giriş reddedildi: {}", err),
                _ => bail!("boş giriş cevabı"),
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use base::message_proto::{Hash, LoginResponse, PeerInfo, TestDelay};
    use hbb_common::{socket_client::connect_tcp, tcp::FramedStream};

    /// Host ilk TestDelay'i Hash ile LoginResponse arasında yollar; sessiz giriş onu cevaplamalı.
    #[tokio::test]
    async fn test_giris_test_delay_cevaplar() {
        let listener = hbb_common::tcp::new_listener("127.0.0.1:0", false)
            .await
            .unwrap();
        let host = listener.local_addr().unwrap().to_string();
        let (tx, rx) = oneshot::channel();
        tokio::spawn(async move {
            let (stream, addr) = listener.accept().await.unwrap();
            let mut s = FramedStream::from(stream, addr);
            let mut msg = Message::new();
            msg.set_hash(Hash::new());
            s.send(&msg).await.unwrap();
            let mut msg = Message::new();
            msg.set_test_delay(TestDelay::new());
            s.send(&msg).await.unwrap();
            let mut cevap = false;
            let mut giris = false;
            while !(cevap && giris) {
                let bytes = s.next().await.unwrap().unwrap();
                match Message::parse_from_bytes(&bytes).unwrap().union {
                    Some(message::Union::TestDelay(_)) => cevap = true,
                    Some(message::Union::LoginRequest(_)) => giris = true,
                    _ => {}
                }
            }
            let mut lr = LoginResponse::new();
            lr.set_peer_info(PeerInfo::new());
            let mut msg = Message::new();
            msg.set_login_response(lr);
            s.send(&msg).await.unwrap();
            tx.send(()).ok();
        });
        let mut stream = connect_tcp(host, 3000).await.unwrap();
        let lc = Arc::new(RwLock::new(LoginConfigHandler::default()));
        let sinir = Instant::now() + Duration::from_secs(5);
        giris(&mut stream, &lc, "x", sinir).await.unwrap();
        rx.await.unwrap();
    }
}
