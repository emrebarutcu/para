#!/usr/bin/env python3
"""App Store imzası (TestFlight iş akışı): App Store Connect API ile bir dağıtım sertifikası ve App Store profili oluşturur.
Özel anahtar bu makinede üretilir ve hiçbir yere yazılmaz: uygulama codesign ile elle imzalanır.

Sertifika yüklemeden sonra silinmez: build App Store incelemesine gönderildiğinde imzası yeniden denetlenir; imzalayan
sertifika iptal edilmişse build TestFlight'ta geçerli görünse de inceleme ITMS-90035 (Invalid Signature) ile reddeder
(8.15.0, build 29). Önceki çalışmaların sertifikaları ("CashFollow CI" adlı profillerinden bulunur) bir sonraki çalışmanın
başında iptal edilir: en yenisi (son yüklenen build'i imzalamıştır) ve incelemede / yayın bekleyen sürüm varken hiçbiri değil.

Neden elle: dağıtım sertifikasının adı hesap sahibinin adıdır ("Apple Distribution: Emre Barutçu"). Xcode'un imzası
gereksinimine (designated requirement) bu adı ayrışmış Unicode ile ("c" + birleşen çengel) yazar, sertifikadaki ad ise
birleşik "ç"dir: imza kendi gereksinimini karşılamaz, App Store Connect ITMS-90035 ile reddeder. Elle imzada gereksinim
addan değil takım kimliğinden (subject.OU) kurulur.
Yayındaki sürümü sertifikanın iptali etkilemez (App Store uygulamayı Apple'ın imzasıyla dağıtır).

  asc_imza.py olustur <çıktı klasörü>   → eski CI sertifikalarını ayıklar; anahtar.pem, sertifika.cer,
                                          profil.mobileprovision, profil-widget.mobileprovision (widget eklentisi,
                                          BUNDLE_ID.widget; App ID'si yoksa oluşturulur); GITHUB_ENV'e CERT_SHA1, id'ler
  asc_imza.py sil <sertifika id> <profil id>   → yalnızca elle
  asc_imza.py durum <build numarası> [bekleme sn]  → App Store Connect'in build'i işlemesini bekler, son build'leri ve
                                                    TestFlight gruplarını yazar; build geçersizse (INVALID) hata

Ortam: KEY_ID, ISSUER_ID, KEY_PATH (.p8), BUNDLE_ID. Gerekli paketler: pyjwt, cryptography.
"""
import base64, json, os, sys, time, urllib.error, urllib.request

import jwt
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.x509.oid import NameOID

API = "https://api.appstoreconnect.apple.com/v1"


def token():
    key = open(os.environ["KEY_PATH"]).read()
    now = int(time.time())
    return jwt.encode({"iss": os.environ["ISSUER_ID"], "iat": now, "exp": now + 900, "aud": "appstoreconnect-v1"},
                      key, algorithm="ES256", headers={"kid": os.environ["KEY_ID"], "typ": "JWT"})


def call(method, path, body=None, yoksa=False):
    req = urllib.request.Request(API + path, method=method, data=json.dumps(body).encode() if body else None,
                                 headers={"Authorization": f"Bearer {token()}", "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=60) as res:
            text = res.read().decode()
            return json.loads(text) if text else None
    except urllib.error.HTTPError as e:
        if yoksa and e.code == 404:
            return None
        text = e.read().decode()[:800]
        if method == "POST" and path == "/certificates" and e.code == 409:
            sys.exit("::error::Dağıtım sertifikası sınırı dolu: developer.apple.com → Certificates'ta incelemede ya da yayın"
                     f" bekleyen build'i imzalamamış eski bir Apple Distribution sertifikasını iptal et. ({text})")
        sys.exit(f"App Store Connect {method} {path}: {e.code} {text}")


def dene(method, path, body=None):
    """call gibi, ama hata olursa durmaz: (başarılı mı, cevap ya da hata metni)"""
    req = urllib.request.Request(API + path, method=method, data=json.dumps(body).encode() if body else None,
                                 headers={"Authorization": f"Bearer {token()}", "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=60) as res:
            text = res.read().decode()
            return True, (json.loads(text) if text else None)
    except urllib.error.HTTPError as e:
        return False, f"{e.code} {e.read().decode()[:400]}"


def apple_ile_giris(bundle_id):
    """Sign in with Apple (APPLE_ID_AUTH) App ID'de açık mı; değilse açar. Profil bu yetenekle üretilir, uygulama
    com.apple.developer.applesignin yetkisiyle imzalanır (GITHUB_ENV SIWA=1). Açılamazsa (API anahtarının yetkisi yoksa)
    uyarı yazar, uygulama bu yetki olmadan imzalanır (SIWA=0): yükleme yine olur, "Apple ile devam et" çalışmaz."""
    ok, caps = dene("GET", f"/bundleIds/{bundle_id}/bundleIdCapabilities?limit=50")
    if ok and any(c["attributes"].get("capabilityType") == "APPLE_ID_AUTH" for c in (caps or {}).get("data", [])):
        print("Sign in with Apple App ID'de açık")
        return True
    ok, cevap = dene("POST", "/bundleIdCapabilities", {"data": {"type": "bundleIdCapabilities",
        "attributes": {"capabilityType": "APPLE_ID_AUTH",
                       "settings": [{"key": "APPLE_ID_AUTH_APP_CONSENT", "options": [{"key": "PRIMARY_APP_CONSENT"}]}]},
        "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": bundle_id}}}}})
    if ok:
        print("Sign in with Apple App ID'de açıldı")
        return True
    print(f"::warning::Sign in with Apple App ID'de açılamadı ({cevap}). developer.apple.com → Identifiers → "
          "app.cashfollow.ios → Sign In with Apple'ı elle aç; bu build'de \"Apple ile devam et\" çalışmaz.")
    return False


def env(name, value):
    with open(os.environ["GITHUB_ENV"], "a") as f:
        f.write(f"{name}={value}\n")


# Bu durumlardaki sürümün build'i henüz Apple'ın imzasıyla dağıtılmıyor: imzalayan sertifikası iptal edilmemeli
BEKLEYEN = {"WAITING_FOR_REVIEW", "IN_REVIEW", "PENDING_DEVELOPER_RELEASE", "PENDING_APPLE_RELEASE", "ACCEPTED",
            "PROCESSING_FOR_APP_STORE", "PROCESSING_FOR_DISTRIBUTION", "WAITING_FOR_EXPORT_COMPLIANCE"}


def ayikla(bundle):
    """Önceki çalışmaların CI sertifikalarını (en yenisi hariç) iptal eder; incelemede / yayın bekleyen sürüm varken hiçbirini."""
    apps = call("GET", f"/apps?filter[bundleId]={bundle}")["data"]
    if apps:
        surumler = call("GET", f"/apps/{apps[0]['id']}/appStoreVersions?limit=20")["data"]
        bekleyen = [f"{v['attributes'].get('versionString')} ({v['attributes'].get('appVersionState') or v['attributes'].get('appStoreState')})"
                    for v in surumler
                    if {v["attributes"].get("appVersionState"), v["attributes"].get("appStoreState")} & BEKLEYEN]
        if bekleyen:
            print(f"İncelemede / yayın bekleyen sürüm var ({', '.join(bekleyen)}): eski sertifikalar iptal edilmez")
            return
    ci = {}   # sertifika id → (en yeni profil tarihi, profil id'leri)
    for p in call("GET", "/profiles?filter[profileType]=IOS_APP_STORE&limit=200")["data"]:
        if not p["attributes"]["name"].startswith("CashFollow CI"):
            continue
        rel = call("GET", f"/profiles/{p['id']}/relationships/certificates?limit=50", yoksa=True) or {"data": []}
        for c in rel["data"]:
            tarih, profiller = ci.get(c["id"], ("", []))
            ci[c["id"]] = (max(tarih, p["attributes"].get("createdDate") or ""), profiller + [p["id"]])
    sirali = sorted(ci.items(), key=lambda x: x[1][0], reverse=True)
    for cert_id, (_, profiller) in sirali[1:]:
        for pid in profiller:
            call("DELETE", f"/profiles/{pid}", yoksa=True)
        call("DELETE", f"/certificates/{cert_id}", yoksa=True)
        print(f"Eski CI sertifikası iptal edildi: {cert_id}")
    if sirali:
        print(f"Son yüklenen build'in sertifikası korunur: {sirali[0][0]}")


def app_id(identifier):
    ids = [x for x in call("GET", f"/bundleIds?filter[identifier]={identifier}&limit=50")["data"]
           if x["attributes"]["identifier"] == identifier]
    return ids[0]["id"] if ids else None


def widget_app_id(identifier):
    """Widget eklentisinin App ID'si (app.cashfollow.ios.widget); yoksa oluşturulur. Yetenek gerekmez: uygulamayla
    paylaşılan Anahtar Zinciri grubu (TEAMID.app.cashfollow.ortak) her profilde izinlidir (Ortak/WidgetVerisi.swift)."""
    var = app_id(identifier)
    if var:
        return var
    ok, cevap = dene("POST", "/bundleIds", {"data": {"type": "bundleIds", "attributes": {
        "identifier": identifier, "name": "CashFollow Widget", "platform": "IOS"}}})
    if not ok:
        sys.exit(f"::error::{identifier} App ID'si oluşturulamadı ({cevap}). developer.apple.com → Identifiers → + → App IDs"
                 f" → App → Explicit, Bundle ID {identifier}, açıklama \"CashFollow Widget\" (yetenek gerekmez); sonra yeniden çalıştır.")
    print(f"{identifier} App ID'si oluşturuldu")
    return cevap["data"]["id"]


def profil(bundle_db_id, cert_id, ad, dosya):
    p = call("POST", "/profiles", {"data": {"type": "profiles",
        "attributes": {"name": ad, "profileType": "IOS_APP_STORE"},
        "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": bundle_db_id}},
                          "certificates": {"data": [{"type": "certificates", "id": cert_id}]}}}})["data"]
    with open(dosya, "wb") as f:
        f.write(base64.b64decode(p["attributes"]["profileContent"]))
    return p


def olustur(out):
    os.makedirs(out, exist_ok=True)
    bundle = os.environ["BUNDLE_ID"]
    uygulama = app_id(bundle)
    if not uygulama:
        sys.exit(f"{bundle} App ID'si yok: developer.apple.com → Identifiers'ta kaydet (SETUP.md → TestFlight)")
    widget = widget_app_id(bundle + ".widget")
    ayikla(bundle)
    env("SIWA", "1" if apple_ile_giris(uygulama) else "0")   # profil yetenekten sonra üretilmeli

    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    csr = (x509.CertificateSigningRequestBuilder()
           .subject_name(x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "CashFollow CI")]))
           .sign(key, hashes.SHA256()))
    cert = call("POST", "/certificates", {"data": {"type": "certificates", "attributes": {
        "certificateType": "DISTRIBUTION", "csrContent": csr.public_bytes(serialization.Encoding.PEM).decode()}}})["data"]
    env("CERT_ID", cert["id"])   # hata olursa da silinsin
    der = base64.b64decode(cert["attributes"]["certificateContent"])
    c = x509.load_der_x509_certificate(der)
    name = c.subject.get_attributes_for_oid(NameOID.COMMON_NAME)[0].value

    # Adları "CashFollow CI" ile başlar: sonraki çalışmada sertifikasıyla birlikte ayıklanır (ayikla)
    calisma = os.environ.get("GITHUB_RUN_ID", int(time.time()))
    profile = profil(uygulama, cert["id"], f"CashFollow CI {calisma}", os.path.join(out, "profil.mobileprovision"))
    env("PROFILE_ID", profile["id"])
    wprofile = profil(widget, cert["id"], f"CashFollow CI Widget {calisma}", os.path.join(out, "profil-widget.mobileprovision"))
    env("WIDGET_PROFILE_ID", wprofile["id"])

    with open(os.path.join(out, "anahtar.pem"), "wb") as f:
        f.write(key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.TraditionalOpenSSL,
                                  serialization.NoEncryption()))
    with open(os.path.join(out, "sertifika.cer"), "wb") as f:
        f.write(der)
    env("CERT_SHA1", c.fingerprint(hashes.SHA1()).hex().upper())
    print(f"Sertifika: {name} ({cert['id']}), profil: {profile['attributes']['name']}")


def sil(cert_id, profile_id):
    if profile_id:
        call("DELETE", f"/profiles/{profile_id}")
    if cert_id:
        call("DELETE", f"/certificates/{cert_id}")
    print("Geçici sertifika ve profil silindi")


def durum(build, wait=900):
    bundle = os.environ["BUNDLE_ID"]
    apps = call("GET", f"/apps?filter[bundleId]={bundle}")["data"]
    if not apps:
        sys.exit(f"App Store Connect'te {bundle} için uygulama kaydı yok (SETUP.md → TestFlight, 2. adım)")
    app = apps[0]["id"]
    deadline = time.time() + wait
    while True:
        builds = call("GET", f"/builds?filter[app]={app}&sort=-uploadedDate&limit=5"
                             "&fields[builds]=version,processingState,uploadedDate,expired")["data"]
        mine = [b for b in builds if b["attributes"]["version"] == str(build)]
        state = mine[0]["attributes"]["processingState"] if mine else "YOK"
        print(f"build {build}: {state}")
        if state in ("VALID", "INVALID", "FAILED") or time.time() > deadline:
            break
        time.sleep(30)
    print("Son build'ler:")
    for b in builds:
        a = b["attributes"]
        print(f"  {a['version']}: {a['processingState']}, yüklendi {a['uploadedDate']}" + (", süresi doldu" if a.get("expired") else ""))
    groups = call("GET", f"/apps/{app}/betaGroups?fields[betaGroups]=name,isInternalGroup,hasAccessToAllBuilds")["data"]
    print("TestFlight grupları:" if groups else "TestFlight grubu yok: App Store Connect → TestFlight → Dahili Test → + ile oluştur")
    for g in groups:
        a = g["attributes"]
        print(f"  {a['name']}: " + ("dahili" if a.get("isInternalGroup") else "harici")
              + (", bütün build'ler" if a.get("hasAccessToAllBuilds") else ""))
    if state in ("INVALID", "FAILED"):
        sys.exit(f"::error::Build {build} {state}: Apple nedenini hesabın e-postasına yazdı (App Store Connect'ten gelen ileti)")
    if state != "VALID":
        print(f"::warning::Build {build} hâlâ {state}; birkaç dakika sonra TestFlight'ta görünür")


if __name__ == "__main__":
    if sys.argv[1:2] == ["olustur"]:
        olustur(sys.argv[2])
    elif sys.argv[1:2] == ["durum"]:
        durum(sys.argv[2], int(sys.argv[3]) if len(sys.argv) > 3 else 900)
    elif sys.argv[1:2] == ["sil"]:
        sil(*(sys.argv[2:4] + ["", ""])[:2])
    else:
        sys.exit(__doc__)
