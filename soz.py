import json,urllib.request,urllib.parse,time
UA={"User-Agent":"MGMuzik/2.0 (https://github.com/mglabs36/MG-Muzik)"}
def get(u,q=None):
    if q:u+="?"+urllib.parse.urlencode(q)
    try:
        r=urllib.request.urlopen(urllib.request.Request(u,headers=UA),timeout=20);return r.status,json.loads(r.read())
    except urllib.error.HTTPError as e:return e.code,None
    except Exception as e:return str(e)[:60],None
S=[("Ahmet Kaya","Başkaldırıyorum",143),("Sagopa Kajmer","366.Gün",474),("Adamlar","Hikaye",298),("Emre Fel","Sana El Pençe Durmam",212),("Adamlar","İnsanın Düştüğü Durumlar",280),("Ahiyan","Kurtulmak",238),("Xero Abbas","Axîn",357),("Sagopa Kajmer","İnsafa Gel",279),("Maviler","Deli Zaman",218),("Ahmet Kaya","Mevsimsiz",0),("Emre Fel","Mevsimsiz",0)]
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
for u in("https://api.lrcmux.dev/","https://api.lrcmux.dev/openapi.json","https://api.lrcmux.dev/docs"):
    try:print(u,urllib.request.urlopen(urllib.request.Request(u,headers=UA),timeout=15).read()[:1500])
    except Exception as e:print(u,e)
