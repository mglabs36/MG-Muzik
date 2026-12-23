import json,urllib.request,urllib.parse,time
UA={"User-Agent":"MGMuzik/2.0 (https://github.com/mglabs36/MG-Muzik)"}
def get(u,q=None):
    if q:u+="?"+urllib.parse.urlencode(q)
    try:
        r=urllib.request.urlopen(urllib.request.Request(u,headers=UA),timeout=20);return r.status,json.loads(r.read())
    except urllib.error.HTTPError as e:return e.code,None
    except Exception as e:return str(e)[:60],None
S=[("Yiğit Tekin","Karabasan Geceler",0),("Yigit Tekin","Karabasan Geceler",0),("Yiğit Tekin","Koftiden",0),("Yiğit Tekin","Karabasan",0)]
def show(tag,st,items):
    if isinstance(items,dict):items=items.get("results") or items.get("data") or [items]
    items=items or []
    print("   ",tag,st,len(items),[((i.get("artistName")or"")[:22],(i.get("trackName")or"")[:34],i.get("duration"),"S" if i.get("syncedLyrics") else "D" if i.get("plainLyrics") else "-") for i in items[:4]],flush=True)
for a,t,d in S:
    print("##",a,"-",t,d)
    for n,b in(("lrclib","https://lrclib.net/api"),("lrcmux","https://api.lrcmux.dev/compat/lrclib/api")):
        show(n+" alan",*get(b+"/search",{"track_name":t,"artist_name":a}))
        show(n+" q",*get(b+"/search",{"q":a+" "+t}))
        show(n+" yalnız ad",*get(b+"/search",{"track_name":t}))
    if d:show("lrcmux get",*get("https://api.lrcmux.dev/compat/lrclib/api/get",{"track_name":t,"artist_name":a,"duration":d}))
    s,j=get("https://api.lyrics.ovh/v1/"+urllib.parse.quote(a)+"/"+urllib.parse.quote(t));print("    ovh",s,len((j or{}).get("lyrics","")))
    s,j=get("https://itunes.apple.com/search",{"term":a+" "+t,"country":"TR","entity":"song","limit":3});print("    itunes",s,[(r["artistName"],r["trackName"],r["trackTimeMillis"]//1000) for r in (j or{}).get("results",[])])
    time.sleep(1)

print("## sanatçının tüm kayıtları")
s,j=get("https://lrclib.net/api/search",{"artist_name":"Yiğit Tekin","q":"Yiğit Tekin"});show("lrclib sanatçı",s,j)
print(len(j or []),sorted({i.get("trackName") for i in j or []}))
s,j=get("https://itunes.apple.com/search",{"term":"Yiğit Tekin Karabasan Geceler","country":"TR","entity":"song","limit":5});print([(r["artistName"],r["trackName"],r["trackTimeMillis"]//1000) for r in (j or{}).get("results",[])])
