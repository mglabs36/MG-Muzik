"""Ad Hoc imzadan önce Apple hesabını hazırlar: telefonları ve uygulama kimliklerini kaydeder.

Gizli değerler ortamdan okunur (ASC_KEY_P8, ASC_KEY_ID, ASC_ISSUER_ID, DEVICE_UDID) ve ekrana yazılmaz.
Kullanım: apple_hazirla.py <anahtar dosyası yolu> <kimlik> [<kimlik> ...]
"""
import base64, json, os, re, subprocess, sys, textwrap, time, urllib.error, urllib.parse, urllib.request

key_path, bundle_ids = sys.argv[1], sys.argv[2:]
missing = [n for n in ("ASC_KEY_P8", "ASC_KEY_ID", "ASC_ISSUER_ID", "DEVICE_UDID") if not os.environ.get(n, "").strip()]
if missing:
    sys.exit("Eksik secret: " + ", ".join(missing))
key_id, issuer = os.environ["ASC_KEY_ID"].strip(), os.environ["ASC_ISSUER_ID"].strip()

# Telefonda kopyalarken bozulan tire ve satır sonlarını düzeltmek için anahtar yeniden biçimlendirilir.
body = re.sub(r"(BEGIN|END) PRIVATE KEY", " ", os.environ["ASC_KEY_P8"], flags=re.I)
body = re.sub(r"[^A-Za-z0-9+/=]", "", body)
with open(os.open(key_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as f:
    f.write("-----BEGIN PRIVATE KEY-----\n" + "\n".join(textwrap.wrap(body, 64)) + "\n-----END PRIVATE KEY-----\n")
if subprocess.run(["openssl", "pkey", "-in", key_path, "-noout"], capture_output=True).returncode:
    sys.exit("ASC_KEY_P8 geçerli bir anahtar değil; .p8 dosyasının tamamı yapıştırılmalı.")

b64 = lambda b: base64.urlsafe_b64encode(b).rstrip(b"=").decode()


def token():
    now = int(time.time())
    head = b64(json.dumps({"alg": "ES256", "kid": key_id, "typ": "JWT"}).encode())
    claims = b64(json.dumps({"iss": issuer, "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"}).encode())
    msg = f"{head}.{claims}"
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", key_path], input=msg.encode(),
                         capture_output=True, check=True).stdout
    # DER (SEQUENCE { r, s }) -> 64 baytlık ham imza
    n = der[3]
    r, s = der[4:4 + n], der[6 + n:]
    return msg + "." + b64(b"".join(int.from_bytes(x, "big").to_bytes(32, "big") for x in (r, s)))


auth = token()


def api(method, path, data=None):
    req = urllib.request.Request("https://api.appstoreconnect.apple.com/v1/" + path, method=method,
                                 data=json.dumps(data).encode() if data else None,
                                 headers={"Authorization": "Bearer " + auth, "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return json.load(r)
    except urllib.error.HTTPError as e:
        try:
            why = "; ".join(f"{x.get('code')}: {x.get('detail')}" for x in json.load(e)["errors"])
        except Exception:
            why = ""
        sys.exit(f"Apple isteği reddetti ({method} {path.split('?')[0]}, {e.code}) {why}")


known = {d["attributes"]["udid"].upper(): d["attributes"] for d in api("GET", "devices?limit=200")["data"]}
for i, udid in enumerate(re.split(r"[\s,;]+", os.environ["DEVICE_UDID"].strip()), 1):
    if not re.fullmatch(r"[0-9A-Fa-f]{8}-[0-9A-Fa-f]{16}|[0-9A-Fa-f]{40}", udid):
        sys.exit(f"DEVICE_UDID içindeki {i}. kod geçerli bir UDID değil.")
    d = known.get(udid.upper())
    if d is None:
        d = api("POST", "devices", {"data": {"type": "devices", "attributes": {
            "name": f"iPhone {i}", "platform": "IOS", "udid": udid}}})["data"]["attributes"]
        print(f"{i}. telefon kaydedildi, durum: {d['status']}")
    else:
        print(f"{i}. telefon zaten kayıtlı, durum: {d['status']}")

team = None
for bid in bundle_ids:
    found = [b for b in api("GET", "bundleIds?limit=200&filter%5Bidentifier%5D=" + urllib.parse.quote(bid))["data"]
             if b["attributes"]["identifier"] == bid]
    b = found[0] if found else api("POST", "bundleIds", {"data": {"type": "bundleIds", "attributes": {
        "identifier": bid, "name": bid.replace(".", " "), "platform": "IOS"}}})["data"]
    team = b["attributes"]["seedId"]
    if bid == bundle_ids[0]:
        have = {c["attributes"]["capabilityType"] for c in api("GET", f"bundleIds/{b['id']}/bundleIdCapabilities")["data"]}
        if "SIRIKIT" not in have:
            api("POST", "bundleIdCapabilities", {"data": {"type": "bundleIdCapabilities", "attributes": {"capabilityType": "SIRIKIT"},
                "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": b["id"]}}}}})
            print("Siri yetkisi açıldı.")
    print(("Kimlik zaten var: " if found else "Kimlik oluşturuldu: ") + bid)

if os.environ.get("GITHUB_ENV"):
    with open(os.environ["GITHUB_ENV"], "a") as f:
        f.write(f"TEAM_ID={team}\n")
