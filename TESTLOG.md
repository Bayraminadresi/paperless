# TESTLOG — T33 Sunum özellikleri doğrulaması

Cihaz: P2129M000751 (debug, arm64, temiz kurulum) · Tarih: 18.11.2026
Sonuçlar kullanıcı bildirimine dayanır. `kaldı` olanlar için TASKS.md sonuna görev açıldı.

## Özellik listesi

| # | Madde | Sonuç | Not |
|---|---|---|---|
| 1 | Kamera çekimi | geçti | |
| 2 | Otomatik kırpma | kaldı | Kamera ekranı belgeyi çevreliyor, ama çekimden sonra `CropScreen` belgeyi otomatik bulamıyor → T34 |
| 3 | Manuel kırpma | geçti | |
| 4 | Perspektif düzeltme | kaldı | Eğik çekim düz çıkmıyor, algılama sorunu → T34 (neden) + T35 (doğrulama) |
| 5 | Filtreler | geçti | |
| 6 | Kontrast | geçti | |
| 7 | Filigran | geçti | |
| 8 | Çizim | kaldı | "Sıfırla" kutucuğu yalnızca paneli açıyor; sıfırlama alttaki "Hepsini sıfırla" ile oluyor → T36 |
| 9 | Tek sayfalı PDF | geçti | |
| 10 | Çok sayfalı PDF | geçti | |
| 11 | JPG kaydı | geçti | |
| 12 | Kalıcılık (SQLite) | geçti | |
| 13 | PDF görüntüleme | geçti | |
| 14 | Paylaşma | geçti | |
| 15 | Yeniden adlandırma | geçti | |
| 16 | Silme | geçti | |
| 17 | Galeriden içe aktarma | geçti | |
| 18 | Flaş | geçti | Her sayfada yeniden açılması gerekir (bilinen, T28) |
| 19 | Sayfa sayacı | geçti | |
| 20 | Çevrimdışı (uçak modu) | geçti | |
| 21 | Galeride görünmeme | geçti | |
| 22 | Ayarlar | geçti | |
| 23 | Gizlilik | geçti | |

## 9 ekranın turu
Kullanıcı: "geri kalan her şey düzgün". Ekran bazında ayrı not alınmadı; yukarıdaki 3 madde dışında sorun bildirilmedi.

## Gözlemler
- Ayarlar "Yakında" bölümünde OCR satırı devre dışı, oysa OCR çalışıyor (T28–T29). Telefonda ayrıca doğrulanmadı; ayrı görev açılmadı.

## PRD §11 "Bitti sayılması" (bulut maddeleri kapsam dışı)

| Madde | Sonuç | Not |
|---|---|---|
| 1. Uygulama açılır, belge taranır (otomatik kenar algılama + perspektif düzeltme) | kaldı | Otomatik kenar algılama ve eğik çekim sorunu → T34, T35. Manuel kırpmayla akış çalışıyor |
| 2. Gerekirse kırpıp düzenlenir | geçti | |
| 3. Çoklu sayfa eklenebilir | geçti | |
| 4. OCR çalıştırılabilir | geçti | |
| 5. PDF veya JPEG olarak cihaza kaydedilir ve paylaşılır | geçti | |
| 6. Kaydedilen belge "Taramalarım" ekranında görünür | geçti | |
| 7. Liste SQLite üzerinden gelir (kapat-aç sonrası da durur) | geçti | |
| 8. Kayıtlı belge yeniden açılıp düzenlenebilir | geçti | |

## Açılan görevler
- T34 — Çekim sonrası otomatik kenar algılamayı düzelt
- T35 — Eğik çekimde perspektif düzeltmeyi doğrula ve düzelt
- T36 — Önizleme araçlarında "Sıfırla" kutucuğu doğrudan sıfırlasın
