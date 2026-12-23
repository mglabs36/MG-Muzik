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

def shape(x,k="",d=0):
    if d>5:return
    if isinstance(x,dict):
        for a,b in list(x.items())[:30]:
            if isinstance(b,(dict,list)):print("    "+"  "*d+a,type(b).__name__,len(b));shape(b,a,d+1)
            else:
                v=str(b)
                print("    "+"  "*d+a,"=",(v[:60] if a.lower() not in("text","lyrics","plain","synced","line","words","lrc","content","value") else "<%d karakter, ilk kelime %s>"%(len(v),v.split()[0] if v.split() else "")))
    elif isinstance(x,list) and x:shape(x[0],k,d+1)
L="https://api.liriqo-alfarrizi.my.id/v1/lyrics"
for n,(a,t,d) in enumerate([S[0],S[6],S[12],S[13],S[14],S[16]]):
    print("##",a,"-",t,d);s1,x=get(L,{"title":t,"artist":a,"duration":d});print("    durum",s1);shape(x)
extra=[("Mahsun","Yaralarini ben sarayım",222),("","Omuzumda Ağlayan Bir Sen",145),("Adamlar","Hikaye",298),("Ahmet Kaya","Olmayan Bir Şarkı Adı",200),("Tarkan","Penceremin Buğusuna",192),("Sagopa Kajmer","İnsafa Gel",279),("Maviler","Deli Zaman",218)]
for a,t,d in extra:
    s1,x=get(L,{"title":t,"artist":a,"duration":d});print("##ek",a,"-",t,s1,str(brief(x))[:260])
r=urllib.request.urlopen(urllib.request.Request(L+"?title=Kuzu+Kuzu&artist=Tarkan",headers=UA));print("    basliklar",{k:v for k,v in r.headers.items() if "rate" in k.lower() or "limit" in k.lower()})
