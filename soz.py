import json,urllib.request,urllib.parse,urllib.error,time
UA={"User-Agent":"MGMuzik/2.0 (https://github.com/mglabs36/MG-Muzik)"}
def get(u,q=None,t=40):
    if q:u+="?"+urllib.parse.urlencode(q)
    try:
        r=urllib.request.urlopen(urllib.request.Request(u,headers=UA),timeout=t);b=r.read()
        try:return r.status,json.loads(b)
        except Exception:return r.status,b[:100].decode("utf8","ignore")
    except urllib.error.HTTPError as e:return e.code,e.read()[:90].decode("utf8","ignore")
    except Exception as e:return "x",str(e)[:60]
S=[("Tarkan","Kuzu Kuzu",236),("Yiğit Tekin","Karabasan Geceler",228),("İlkay Akkaya","Ya Rab Bu Ne Derttir",273),("Mahsun Kırmızıgül","Yaralarını Ben Sarayım",222),("Mahsun Kırmızıgül","Seni Her Nefeste",243),("Ozan Manas","Yeter Gözlerin",227),("Ozan Manas","Unuturum",276),("Berhan Arısoy","Sevemezsin",200),("Olgun Eren","Sultan Suyu",366),("Arin Artan","Tu Çuyi Şunda",262),("Nishtiman","Urmiye",364),("Rewşan & Murad Demir","Nîmokê",259),("Rewşan","Nîmokê",259),("Asemira","Omuzumda Ağlayan Bir Sen",145),("Nazlıcan Kübra Ulutaş","Penceremin Buğusuna",192),("Cengîz Yazgî","Quling",139),("Zeki Erdem","Sen Uykudayken",299),("Xero Abbas","Axîn",357)]
q=urllib.parse.quote
def brief(x):
    if isinstance(x,dict):
        d=x.get("data")if isinstance(x.get("data"),(list,dict)) else x
        if isinstance(d,list):
            return len(d),[(str(i.get("artistName") or i.get("artist"))[:20],str(i.get("songTitle") or i.get("title") or i.get("trackName"))[:30],i.get("durationSeconds") or i.get("duration"),bool(i.get("syncedLyrics")),bool(i.get("plainLyric") or i.get("plainLyrics"))) for i in d[:3]]
        return {k:(len(v) if isinstance(v,(str,list,dict)) and len(str(v))>60 else v) for k,v in d.items()}
    if isinstance(x,list):return len(x),[(i.get("artistName"),i.get("trackName"),i.get("duration"),bool(i.get("syncedLyrics")),bool(i.get("plainLyrics"))) for i in x[:3] if isinstance(i,dict)]
    return x
dead={}
for a,t,d in S:
    print("##",a,"-",t,d)
    T=[("lrclib",lambda:get("https://lrclib.net/api/search",{"track_name":t})),
     ("simp",lambda:get("https://api-lyrics.simpmusic.org/v1/search",{"q":a+" "+t})),
     ("simp ad",lambda:get("https://api-lyrics.simpmusic.org/v1/search/title",{"title":t})),
     ("boidu",lambda:get("https://lyrics-api.boidu.dev/getLyrics",{"a":a,"s":t,"d":d})),
     ("lyrist",lambda:get("https://lyrist.vercel.app/api/"+q(t)+"/"+q(a))),
     ("liriqo",lambda:get("https://api.liriqo-alfarrizi.my.id/v1/lyrics",{"title":t,"artist":a,"duration":d})),
     ("lyrica",lambda:get("https://test-0k.onrender.com/lyrics/",{"artist":a,"song":t},70)),
     ("astrid",lambda:get("https://lyrics.astrid.sh/api/search/",{"q":a+" "+t}))]
    for n,f in T:
        if dead.get(n,0)>=3:continue
        s,x=f()
        if s=="x" or (isinstance(s,int) and s>=500):dead[n]=dead.get(n,0)+1
        print("   ",n,s,str(brief(x))[:330],flush=True)
    time.sleep(.5)
