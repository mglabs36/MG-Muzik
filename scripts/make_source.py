"""SideStore / AltStore kaynağı üretir: make_source.py <sürüm> <derleme> <ipa> <çıktı>"""
import datetime, json, os, plistlib, re, sys, zipfile

version, build, ipa, out = sys.argv[1:5]
repo = "https://github.com/mglabs36/MG-Muzik"
with zipfile.ZipFile(ipa) as z:
    info = plistlib.loads(z.read("Payload/MGMuzik.app/Info.plist"))
if info["CFBundleShortVersionString"] != version:
    sys.exit("IPA sürümü uyuşmuyor: " + info["CFBundleShortVersionString"])

news = open("YENILIKLER.md", encoding="utf-8").read()
latest = re.split(r"(?m)^## .*\n", news)[1].strip()
app = {
    "name": "MG Müzik",
    "bundleIdentifier": info["CFBundleIdentifier"],
    "developerName": "MGLabs by Mahsun",
    "subtitle": "Kendi müzik arşivin, cebinde",
    "localizedDescription": "Kendi şarkılarını iPhone'unda dinle: akıllı geçişler, boşluksuz çalma, ekolayzer, şarkı sözleri, akıllı listeler ve kişisel mix'ler. Hesap, reklam ve abonelik yok.",
    "iconURL": "https://raw.githubusercontent.com/mglabs36/MG-Muzik/main/MGMuzik/Assets.xcassets/AppIcon.appiconset/icon.png",
    "tintColor": "#7D4DFA",
    "category": "entertainment",
    "versions": [{
        "version": version,
        "buildVersion": build,
        "date": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "localizedDescription": latest,
        "downloadURL": repo + "/releases/download/latest/MG-Muzik.ipa",
        "size": os.path.getsize(ipa),
        "minOSVersion": info["MinimumOSVersion"],
    }],
    "appPermissions": {
        "entitlements": ["com.apple.security.application-groups"],
        "privacy": {k: v for k, v in info.items() if k.endswith("UsageDescription")},
    },
}
source = {"name": "MGLabs", "identifier": "com.mgmuzik.source", "website": repo, "tintColor": "#7D4DFA",
          "iconURL": app["iconURL"], "apps": [app], "news": []}
json.dump(source, open(out, "w", encoding="utf-8"), ensure_ascii=False, indent=2)
print(json.dumps(source, ensure_ascii=False, indent=2))
