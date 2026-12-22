# MG Müzik

iOS için şık ve hızlı bir müzik çalar (SwiftUI, iOS 17+). Cihazındaki ses dosyalarını çalar.

## Özellikler
- Parça geçişleri: AutoMix (tempo, ton ve bitiş analiziyle) veya süresi ayarlanan çapraz geçiş; albümlerde boşluksuz çalma
- Dolby Atmos / Dolby Audio dosyaları için sistem oynatıcısı (Otomatik, Hep Açık, Kapalı)
- Parametrik ekolayzer (10 banda kadar), yankı, mono, sol/sağ denge, parçaya veya albüme göre ses seviyesi dengeleme
- Etiket düzenleme: başlık, sanatçı, albüm, tür, yıl, parça no ve kapak ses dosyasının içine yazılır (MP3, AAC, M4A/M4B/MP4, FLAC, WAV, AIFF)
- Otomatik etiket düzeltme önerileri (iTunes Arama, MusicBrainz)
- Şarkı sözleri (LRCLIB, LRCMux, lyrics.ovh, .lrc, gömülü), büyük metin ve telaffuz; sözleri ses dosyasının içine gömme
- Arama: şarkı, sanatçı, albüm, söz, tür, ruh hali
- Kişisel mix'ler, geçmişe duyarlı karıştırma, sonsuz otomatik çalma
- Mini oynatıcı ve kapakta kaydırma/dokunma hareketleri, animasyonlu kapak, geçiş efektleri, dinamik renk, spektrum ve osiloskop
- Widget, Canlı Etkinlik / Dynamic Island, Siri ve Kısayollar, Handoff, kulaklık dokunma ayarları
- Akıllı listeler, klasör görünümü, liste kapağı, M3U içe/dışa aktarma, toplu etiket düzenleme
- Bilgisayardan Wi-Fi ile şarkı aktarma, sesli kitap bölümleri, şarkıya özel ekolayzer, yıl özeti
- SideStore kaynağı: `https://github.com/mglabs36/MG-Muzik/releases/download/latest/apps.json`
- Çalma listeleri, favoriler, istatistikler, çift kopya bulma, yedekleme, uyku zamanlayıcısı, sesli kitap modu

## Yapı
- `project.yml`: XcodeGen yapılandırması (Xcode projesi derleme sırasında üretilir)
- `MGMuzik/Models`, `Services`, `Views`: SwiftUI kaynak kodları
- `Shared`, `Widgets`: widget ve Canlı Etkinlik
- `Tests`: birim ve ekran testleri (Actions > Test ile elle çalıştırılır)
- `.github/workflows/build-ipa.yml`: imzasız IPA üreten GitHub Actions

## IPA alma
`main` dalına her değişiklik gönderildiğinde Actions imzasız IPA üretir.
Her derlemede sürüm numarası kendiliğinden yükselir.
Releases bölümünden `MG-Muzik.ipa` dosyasını indir. SideStore imzalamayı kendisi yapar.
