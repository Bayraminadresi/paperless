# Paperless

Paperless, belgeleri telefonla tarayıp düzenleyen ve PDF/JPG olarak kaydeden, **internetsiz çalışan** bir Android uygulamasıdır.

**Amaç ve gizlilik hedefi:** Tarama, düzenleme ve PDF üretimi tamamen cihazda yapılır. Dosyalar uygulamanın özel alanında tutulur (galeriden ayrıdır) ve **hiçbir şey sunucuya yüklenmez**.

## Özellikler

- Kamera ile tarama (otomatik / manuel çekim, meşale) veya galeriden içe aktarma
- Belge kenarı algılama ve perspektif düzeltme (OpenCV)
- Düzenleme araçları ve çok sayfalı belge oluşturma
- PDF veya JPG olarak kaydetme, paylaşma
- Klasörler, arama ve belge modları (Belge, Kartvizit, Beyaz Tahta, Fiş)
- Belge görüntüleme, kayıtlı belgeye sayfa ekleme
- OCR (isteğe bağlı): belgedeki metni cihazda tanıma
- Ayarlar ve Gizlilik ekranı
- Material 3 tasarım, Türkçe arayüz

## Teknoloji

Flutter + Dart, OpenCV (`opencv_dart`), SQLite (`sqflite`), `pdf`, `camera`, `share_plus`, `image_picker`, `google_mlkit_text_recognition`.

## Kurulum

Gereksinimler: Flutter 3.50.0 (Dart SDK `^3.14.0`), Android SDK, Android 14+ (minSdk 34) bir cihaz.

```
git clone <repo-adresi>
cd paperless
flutter pub get
flutter run
```

- **İlk derleme uzun sürer ve internet ister:** `opencv_dart` OpenCV'yi indirip derler. Sonraki derlemeler hızlıdır.
- **Kamera testi için gerçek telefon önerilir.** Telefonda USB hata ayıklamayı açın, `flutter devices` ile cihazın göründüğünü doğrulayın, sonra `flutter run` çalıştırın. Emülatörde kamera yoktur; galeriden içe aktarma kullanılır.
- Yalnızca APK üretmek için: `flutter build apk --debug --target-platform android-arm64`

## Ekip

| Ad | Görev |
|---|---|
| Rojhat Çetin | Proje Yöneticisi ve Arayüz |
| Yusuf Emre Gözcü | Veri Yönetimi, PDF ve Tanıtım |
| Bayram Külter | Kamera ve Görüntü İşleme |
