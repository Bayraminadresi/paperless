<p align="center"><img src="docs/logo.svg" width="120" alt="Paperless logo"></p>

# Paperless

Paperless, belgeleri telefonla tarayıp düzenleyen ve PDF/JPG olarak kaydeden, **internetsiz çalışan** bir Android uygulamasıdır.

**Amaç ve gizlilik hedefi:** Tarama, düzenleme ve PDF üretimi tamamen cihazda yapılır. Dosyalar uygulamanın özel alanında tutulur (galeriden ayrıdır) ve **hiçbir şey sunucuya yüklenmez**. Uygulamanın İnternet izni yoktur (ML Kit'in eklediği izin manifestte kaldırılır; OCR uygulamaya gömülü modelle çalışır).

## Özellikler

- Kamera ile tarama (otomatik / sürekli / manuel çekim, meşale; tarama hep otomatik modda açılır) veya galeriden içe aktarma (birden çok fotoğraf bir seferde, otomatik kırpılarak). Otomatik mod ortada kâğıt yoksa çekmez; açık renkli masada da kâğıdı bulur
- Sürekli mod (açık kitap): iki sayfayı ortadaki kıvrım çizgisinden ayırır (açık renkli masada da); önce solu sonra sağı ekler, sayfa çevrilince devam eder; aynı sayfayı ikinci kez almaz, bulanık çıkanı yeniden dener. "Bitir" sayfa listesini açar. Tek kâğıt için otomatik mod kullanılır
- Belge kenarı algılama ve perspektif düzeltme (OpenCV)
- Düzenleme araçları (filtre, gölge kaldırma, filigran, çizim), sayfa döndürme ve çok sayfalı belge oluşturma; sayfalar listeden tek tek düzenlenir (önceki/sonraki sayfa), sıraları basılı tutup sürükleyerek değiştirilir, filtre ya da filigran tek dokunuşla tüm sayfalara uygulanır
- PDF veya JPG olarak kaydetme (çok sayfalı belgede PDF seçili gelir), paylaşma; PDF'ler aranabilir (tanınan metin PDF'in içine gömülür)
- Klasörler (klasörü basılı tut ya da seçiliyken ⋯: yeniden adlandır, sil — belgeler silinmez; belgeyi menüden ya da çoklu seçimle klasöre taşı), arama ve belge modları (Belge, Kimlik Kartı)
- Belge görüntüleme, kayıtlı belgeye sayfa ekleme; silinen belge birkaç saniye "Geri al" ile geri getirilir
- Metin tanıma sayfa başına saklanır: sayfa silmek, sıralamak ya da tek sayfayı döndürmek yalnız değişen sayfayı yeniden tanıtır
- OCR her belgede: metin cihazda tanınır, ana ekrandaki arama belgelerin içeriğinde de arar (Türkçe harflere duyarlı); sonuçta kelimenin geçtiği cümle ve sayfa görünür, belge bütün sayfaları alt alta gösterilerek açılır, kelime sayfalarda sarıyla işaretlenir; alttaki çubukla (ör. 2 / 8) eşleşmeler arasında gezilir; eski sürümlerde metinsiz kaydedilen belgeler açılışta arka planda tanınır. Önizlemede metin kutularını seçip kopyalama
- İmza: imzanı bir kez çiz (İmzalarım), taranan ya da kayıtlı belgeye istediğin yere ekle
- Kimlik kartı modu: ön ve arka yüz tek A4 sayfaya gerçek boyutta yan yana
- İlk açılışta çizimli tanıtım (7 sayfa; Ayarlar → Tanıtımı tekrar göster)
- Uygulamayı paylaş: indirme bağlantısı ya da internetsiz kurulum dosyası (APK); Ayarlar'ın altında sürüm numarası
- Material 3 tasarım, Türkçe arayüz

## Teknoloji

Flutter + Dart, OpenCV (`opencv_dart`), SQLite (`sqflite`), `pdf`, `camera`, `share_plus`, `image_picker`, `google_mlkit_text_recognition`.

## Kurulum

Gereksinimler: Flutter 3.50.0 (Dart SDK `^3.14.0`), Android SDK, Android 7.0+ (minSdk 24) bir cihaz.

```
git clone https://github.com/Bayraminadresi/paperless.git
cd paperless
flutter pub get
flutter run
```

- **İlk derleme uzun sürer ve internet ister:** `opencv_dart` OpenCV'yi indirip derler. Sonraki derlemeler hızlıdır.
- **Kamera testi için gerçek telefon önerilir.** Telefonda USB hata ayıklamayı açın, `flutter devices` ile cihazın göründüğünü doğrulayın, sonra `flutter run` çalıştırın. Emülatörde kamera yoktur; galeriden içe aktarma kullanılır.
- Yalnızca APK üretmek için: `flutter build apk --debug --target-platform android-arm64`
- Release imzası `android/key.properties` dosyasından okunur (git dışında); dosya yoksa debug anahtarı kullanılır.
- Mağaza sürümü (Galaxy Store) ayrı paket adı (`io.github.bayraminadresi.paperless`) ve ayrı anahtarla (`android/store-key.properties`, git dışında) derlenir; GitHub sürümünün yanına kurulur: `flutter build apk --release --target-platform android-arm,android-arm64 -P store=true --dart-define=STORE=true`

## Ekip

| Ad | Görev |
|---|---|
| Rojhat Çetin | Proje Yöneticisi ve Arayüz |
| Yusuf Emre Gözcü | Veri Yönetimi, PDF ve Tanıtım |
| Bayram Külter | Kamera ve Görüntü İşleme |

## Lisans

MIT — ayrıntı için [LICENSE](LICENSE).
