# App Store Connect API ile geçici iOS dağıtım imzası (CI). Kullanım:
#   python3 asc_imza.py kur  <bundle> <cikis_klasoru>  -> dagitim.p12 (parola: uzak), profil.mobileprovision, kimlik.json
#   python3 asc_imza.py sil  <cikis_klasoru>            -> profil + sertifikayı siler (TestFlight yapısı Apple'ca yeniden imzalanır)
# Ortam: ASC_KEY_ID, ASC_ISSUER, ASC_KEY_PATH (.p8)
import base64, json, os, subprocess, sys, time, urllib.request
import jwt
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.x509.oid import NameOID

def ortam(ad):
    return "".join(c for c in os.environ[ad] if c.isalnum() or c == "-")

tok = jwt.encode({"iss": ortam("ASC_ISSUER"), "iat": int(time.time()), "exp": int(time.time()) + 1200, "aud": "appstoreconnect-v1"},
                 open(os.environ["ASC_KEY_PATH"]).read(), algorithm="ES256", headers={"kid": ortam("ASC_KEY_ID"), "typ": "JWT"})


def istek(m, yol, govde=None):
    r = urllib.request.Request("https://api.appstoreconnect.apple.com" + yol, method=m,
                               data=json.dumps(govde).encode() if govde else None,
                               headers={"Authorization": "Bearer " + tok, "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(r) as y:
            b = y.read()
            return json.loads(b) if b else {}
    except urllib.error.HTTPError as e:
        sys.exit(f"{m} {yol} -> {e.code}: {e.read().decode()[:600]}")


def kur(bundle, cikis, tur="IOS_APP_STORE"):
    os.makedirs(cikis, exist_ok=True)
    adhoc = tur == "IOS_APP_ADHOC"
    kalintilari_sil()
    if adhoc:
        kalintilari_sil("Uzak AdHoc ")
    anahtar = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    csr = x509.CertificateSigningRequestBuilder().subject_name(
        x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "Uzak CI")])).sign(anahtar, hashes.SHA256())
    s = istek("POST", "/v1/certificates", {"data": {"type": "certificates", "attributes": {
        "certificateType": "DISTRIBUTION", "csrContent": csr.public_bytes(serialization.Encoding.PEM).decode()}}})["data"]
    kimlik = {"sertifika": s["id"]}
    json.dump(kimlik, open(f"{cikis}/kimlik.json", "w"))
    sert = x509.load_der_x509_certificate(base64.b64decode(s["attributes"]["certificateContent"]))
    from cryptography.hazmat.primitives.serialization import pkcs12
    # macOS security import yalnız eski (3DES/SHA1) p12'yi kabul ediyor; macOS openssl'i LibreSSL, -legacy yok.
    sifre = (serialization.PrivateFormat.PKCS12.encryption_builder().kdf_rounds(50000)
             .key_cert_algorithm(pkcs12.PBES.PBESv1SHA1And3KeyTripleDESCBC).hmac_hash(hashes.SHA1()).build(b"uzak"))
    open(f"{cikis}/dagitim.p12", "wb").write(pkcs12.serialize_key_and_certificates(b"Uzak CI", anahtar, sert, None, sifre))
    b = istek("GET", f"/v1/bundleIds?filter[identifier]={bundle}")["data"]
    b = [x for x in b if x["attributes"]["identifier"] == bundle]
    if not b:
        sys.exit(f"bundle {bundle} kayıtlı değil")
    # Ad Hoc: sertifika ve profil kalıcı (iptal edilirse kurulu uygulama açılmaz), adı "Uzak AdHoc".
    ad = f"Uzak {'AdHoc' if adhoc else 'CI'} {int(time.time())}"
    iliski = {"bundleId": {"data": {"type": "bundleIds", "id": b[0]["id"]}},
              "certificates": {"data": [{"type": "certificates", "id": s["id"]}]}}
    if adhoc:
        cihazlar = istek("GET", "/v1/devices?filter[platform]=IOS&filter[status]=ENABLED&limit=200")["data"]
        iliski["devices"] = {"data": [{"type": "devices", "id": c["id"]} for c in cihazlar]}
        print("ad hoc cihaz sayısı:", len(cihazlar))
    p = istek("POST", "/v1/profiles", {"data": {"type": "profiles", "attributes": {"name": ad, "profileType": tur},
                                                "relationships": iliski}})["data"]
    kimlik.update(kalici=adhoc, profil=p["id"], profil_ad=ad, profil_uuid=p["attributes"]["uuid"], sert_ad=sert.subject.get_attributes_for_oid(NameOID.COMMON_NAME)[0].value)
    json.dump(kimlik, open(f"{cikis}/kimlik.json", "w"))
    open(f"{cikis}/profil.mobileprovision", "wb").write(base64.b64decode(p["attributes"]["profileContent"]))
    print("sertifika + profil hazır:", kimlik["sert_ad"], ad)


def dene(m, yol):
    try:
        istek(m, yol)
        return True
    except SystemExit as e:
        print("uyarı:", e)
        return False


def kalintilari_sil(onek="Uzak CI "):
    # Önceki "Uzak CI" kalıntıları; Ad Hoc'ta eski "Uzak AdHoc" imzası (sertifika sınırı 3, yenisi yerine geçer).
    for p in istek("GET", "/v1/profiles?limit=200")["data"]:
        if p["attributes"]["name"].startswith(onek):
            sertler = istek("GET", f"/v1/profiles/{p['id']}/certificates")["data"]
            dene("DELETE", f"/v1/profiles/{p['id']}")
            for s in sertler:
                dene("DELETE", f"/v1/certificates/{s['id']}")


def sil(cikis):
    try:
        k = json.load(open(f"{cikis}/kimlik.json"))
    except FileNotFoundError:
        return
    if k.get("kalici"):
        print("ad hoc imza kalıcı, silinmedi")
        return
    if k.get("profil"):
        dene("DELETE", f"/v1/profiles/{k['profil']}")
    dene("DELETE", f"/v1/certificates/{k['sertifika']}")
    print("geçici sertifika ve profil silindi")


if __name__ == "__main__":
    kur(*sys.argv[2:5]) if sys.argv[1] == "kur" else sil(sys.argv[2])
