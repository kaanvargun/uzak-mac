# App Store Connect API ile iOS profili (CI). Sertifika ÜRETMEZ: tüm uygulamalar tek ortak dağıtım sertifikasını kullanır
# (Uzak\apple-imza\ortak-sertifika.py; p12'si secret ORTAK_P12_BASE64). Kullanım:
#   python3 asc_imza.py kur <bundle> <cikis> <IOS_APP_ADHOC|IOS_APP_STORE> <onek>  -> profil.mobileprovision, kimlik.json
#   python3 asc_imza.py sil <cikis>   -> geçici (App Store) profili ve otomatik imzanın açtığı geliştirme sertifikalarını siler
# Ortam: ASC_KEY_ID, ASC_ISSUER, ASC_KEY_PATH (.p8), ORTAK_SERT_ID
import base64, json, os, sys, time, urllib.request
import jwt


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


def dene(m, yol):
    try:
        istek(m, yol)
        return True
    except SystemExit as e:
        print("uyarı:", e)
        return False


def kur(bundle, cikis, tur, onek):
    os.makedirs(cikis, exist_ok=True)
    adhoc = tur == "IOS_APP_ADHOC"
    sert = ortam("ORTAK_SERT_ID")
    b = [x for x in istek("GET", f"/v1/bundleIds?filter[identifier]={bundle}")["data"] if x["attributes"]["identifier"] == bundle]
    if not b:  # ilk çalıştırmada paket kimliğini kaydet
        b = [istek("POST", "/v1/bundleIds", {"data": {"type": "bundleIds", "attributes": {
            "identifier": bundle, "name": onek, "platform": "IOS"}}})["data"]]
        print("bundle kaydedildi:", bundle)
    # bu uygulamanın eski profilleri (Ad Hoc'ta eskisi yenisiyle değişir; profil silmek kurulu uygulamayı bozmaz, sertifika aynı)
    tag = f"{onek} {'AdHoc' if adhoc else 'CI'} "
    for p in istek("GET", "/v1/profiles?limit=200")["data"]:
        if p["attributes"]["name"].startswith(tag):
            dene("DELETE", f"/v1/profiles/{p['id']}")
    ad = f"{tag}{int(time.time())}"
    iliski = {"bundleId": {"data": {"type": "bundleIds", "id": b[0]["id"]}},
              "certificates": {"data": [{"type": "certificates", "id": sert}]}}
    if adhoc:
        cihazlar = istek("GET", "/v1/devices?filter[platform]=IOS&filter[status]=ENABLED&limit=200")["data"]
        iliski["devices"] = {"data": [{"type": "devices", "id": c["id"]} for c in cihazlar]}
        print("ad hoc cihaz sayısı:", len(cihazlar))
    p = istek("POST", "/v1/profiles", {"data": {"type": "profiles", "attributes": {"name": ad, "profileType": tur},
                                                "relationships": iliski}})["data"]
    json.dump({"kalici": adhoc, "profil": p["id"], "profil_ad": ad, "profil_uuid": p["attributes"]["uuid"]}, open(f"{cikis}/kimlik.json", "w"))
    open(f"{cikis}/profil.mobileprovision", "wb").write(base64.b64decode(p["attributes"]["profileContent"]))
    print("profil hazır:", ad)


def sil(cikis):
    try:
        k = json.load(open(f"{cikis}/kimlik.json"))
        if not k.get("kalici"):
            dene("DELETE", f"/v1/profiles/{k['profil']}")
    except FileNotFoundError:
        pass
    # otomatik imzalı arşiv her temiz makinede bir geliştirme sertifikası açar: birikmesin
    for c in istek("GET", "/v1/certificates?filter[certificateType]=DEVELOPMENT&limit=200")["data"]:
        if c["attributes"]["name"] == "Apple Development: Created via API":
            dene("DELETE", f"/v1/certificates/{c['id']}")
    print("temizlendi")


if __name__ == "__main__":
    kur(*sys.argv[2:6]) if sys.argv[1] == "kur" else sil(sys.argv[2])
