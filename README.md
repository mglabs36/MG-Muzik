# MG Müzik

iOS için şık ve hızlı bir müzik çalar (SwiftUI, iOS 16+). Cihazındaki ses dosyalarını çalar.

## Özellikler
- Ana Sayfa: karışık çal, son çalınanlar, en çok çalınanlar, yeni eklenenler, albümler
- Kitaplık: şarkılar, albümler, sanatçılar, favoriler
- Çalma listeleri (oluştur, yeniden adlandır, sırala, şarkı ekle/çıkar)
- Genel arama
- Tam ekran oynatıcı: albüm kapağından türetilen dinamik arka plan, oynatma hızı, uyku zamanlayıcısı, AirPlay, sıra yönetimi (sıradaki olarak çal, sıraya ekle)
- Arka planda çalma, kilit ekranı ve Denetim Merkezi kontrolleri, kulaklık çıkarılınca duraklatma
- MP3, M4A, AAC, WAV, AIFF, FLAC desteği; etiketlerden şarkı adı, sanatçı, albüm ve kapak okuma
- Şarkı sözleri (.lrc veya gömülü), ekolayzer (5 bant + hazır ayarlar), vurgu rengi ve tema seçenekleri
- Şarkı bilgisi ve kapak düzenleme, sesli kitap modu (kaldığın yerden devam, 15 sn sarma), dinleme istatistikleri
- Son çalınanı hatırlama, yedekle ve geri yükle
- Düzenlenen şarkı adı/sanatçı/albüm/kapak ses dosyasının kendisine de yazılır (MP3, M4A/M4B, FLAC)
- Şarkılar arası yumuşak geçiş (crossfade), ses seviyesi eşitleme, yatay ekran düzeni
- Çift kopya bulma ve temizleme
- Şarkı sözlerini LRCLIB'den otomatik veya toplu indirme
- Dosyalar uygulamasında "MG Müzik > Music" klasörüne atılan şarkılar otomatik eklenir

## Yapı
- `project.yml`: XcodeGen yapılandırması (Xcode projesi derleme sırasında üretilir)
- `MGMuzik/Models`, `Services`, `Views`: SwiftUI kaynak kodları
- `scripts/make_icon.py`: uygulama ikonunu üretir
- `.github/workflows/build-ipa.yml`: imzasız IPA üreten GitHub Actions

## IPA alma
`main` dalına her değişiklik gönderildiğinde Actions imzasız IPA üretir.
Releases bölümünden `MG-Muzik.ipa` dosyasını indir. SideStore imzalamayı kendisi yapar.
