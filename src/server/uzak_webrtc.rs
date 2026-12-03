//! Uzak: web istemcisi için WebRTC P2P. VDS'teki OSS hbbs WebRTC sinyalini taşımadığı için
//! teklif/cevap/adaylar zaten doğrulanmış ve şifreli relay oturumunun içinden gider. DataChannel
//! açılınca üzerinde ikinci, sıradan bir oturum kurulur; istemci sonra relay'i kapatır.
use std::{collections::HashMap, net::SocketAddr, sync::Mutex};

use base::message_proto::{Message, Misc, UzakWebrtc};
use hbb_common::{config::CONNECT_TIMEOUT, log, tokio::sync::mpsc, webrtc::WebRTCStream, Stream};

use super::{ConnectionMeta, ServerPtrWeak};

lazy_static::lazy_static! {
    // Bağlantı kimliği -> tarayıcıdan gelen ICE adaylarının kanalı.
    static ref ADAYLAR: Mutex<HashMap<i32, mpsc::UnboundedSender<String>>> = Default::default();
    // Devir anahtarı -> (onaylı oturumun eş ID'si, verildiği an). Tek kullanımlık.
    static ref DEVIRLER: Mutex<HashMap<String, (String, std::time::Instant)>> = Default::default();
}

const DEVIR_SURESI: std::time::Duration = std::time::Duration::from_secs(30);

/// Masaüstü istemci DataChannel'da onaylı relay oturumundan aldığı anahtarla girer; aynı eş ID'si,
/// 30 sn içinde ve tek sefer ise onaysız kabul edilir.
pub fn devir_gecerli(bilet: &str, kaynak: &str) -> bool {
    let Some(anahtar) = bilet.strip_prefix("devir:") else {
        return false;
    };
    let mut devirler = DEVIRLER.lock().unwrap();
    devirler.retain(|_, (_, an)| an.elapsed() < DEVIR_SURESI);
    matches!(devirler.remove(anahtar), Some((es, _)) if es == kaynak)
}

fn devir_uret(kaynak: &str) -> String {
    let anahtar: String = hbb_common::sodiumoxide::randombytes::randombytes(32)
        .iter()
        .map(|b| format!("{:02x}", b))
        .collect();
    DEVIRLER
        .lock()
        .unwrap()
        .insert(anahtar.clone(), (kaynak.to_owned(), std::time::Instant::now()));
    anahtar
}

fn mesaj(w: UzakWebrtc) -> Message {
    let mut misc = Misc::new();
    misc.set_uzak_webrtc(w);
    let mut msg = Message::new();
    msg.set_misc(misc);
    msg
}

pub fn isle<F>(
    w: UzakWebrtc,
    conn_id: i32,
    gonder: F,
    server: ServerPtrWeak,
    addr: SocketAddr,
    kaynak: String,
) where
    F: Fn(Message) + Send + Sync + 'static,
{
    if !w.aday.is_empty() {
        if let Some(tx) = ADAYLAR.lock().unwrap().get(&conn_id) {
            tx.send(w.aday).ok();
        }
        return;
    }
    if w.teklif.is_empty() {
        return;
    }
    let (aday_tx, mut aday_rx) = mpsc::unbounded_channel::<String>();
    ADAYLAR.lock().unwrap().insert(conn_id, aday_tx);
    hbb_common::tokio::spawn(async move {
        let mut stream = match WebRTCStream::new(&w.teklif, false, CONNECT_TIMEOUT).await {
            Ok(s) => s,
            Err(err) => {
                log::warn!("uzak webrtc: cevap kurulamadı: {}", err);
                ADAYLAR.lock().unwrap().remove(&conn_id);
                gonder(mesaj(UzakWebrtc {
                    hata: err.to_string(),
                    ..Default::default()
                }));
                return;
            }
        };
        gonder(mesaj(UzakWebrtc {
            cevap: stream.local_endpoint().to_owned(),
            devir: if kaynak.is_empty() {
                String::new()
            } else {
                devir_uret(&kaynak)
            },
            ..Default::default()
        }));
        let gonder = std::sync::Arc::new(gonder);
        if let Some(mut yerel) = stream.take_local_ice_rx() {
            let gonder = gonder.clone();
            hbb_common::tokio::spawn(async move {
                while let Some(aday) = yerel.recv().await {
                    gonder(mesaj(UzakWebrtc {
                        aday,
                        ..Default::default()
                    }));
                }
            });
        }
        let uzak = stream.clone();
        hbb_common::tokio::spawn(async move {
            while let Some(aday) = aday_rx.recv().await {
                if let Err(err) = uzak.add_remote_ice_candidate(&aday).await {
                    log::debug!("uzak webrtc: aday eklenemedi: {}", err);
                }
            }
        });
        let sonuc = stream.wait_connected(CONNECT_TIMEOUT).await;
        ADAYLAR.lock().unwrap().remove(&conn_id);
        if let Err(err) = sonuc {
            log::warn!("uzak webrtc: bağlanamadı: {}", err);
            stream.close().await;
            return;
        }
        log::info!(
            "uzak webrtc: DataChannel açıldı (relay: {:?})",
            stream.is_relayed().await
        );
        let Some(server) = server.upgrade() else {
            stream.close().await;
            return;
        };
        let kapat = stream.clone();
        if let Err(err) = super::create_tcp_connection(
            server,
            Stream::WebRTC(stream),
            addr,
            true,
            ConnectionMeta {
                control_permissions: None,
                controlled_context: None,
            },
        )
        .await
        {
            log::warn!("uzak webrtc: oturum kurulamadı: {}", err);
        }
        kapat.close().await;
    });
}
