# google_mlkit_text_recognition, kullanılmayan dil paketlerinin (Çince, Japonca,
# Korece, Devanagari) sınıflarına başvuruyor; bu paketler projede yok. R8 bu
# yüzden release derlemesini durdurmasın.
-dontwarn com.google.mlkit.vision.text.chinese.**
-dontwarn com.google.mlkit.vision.text.devanagari.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**

# ML Kit, başlangıçta registrar sınıflarını yansıma (reflection) ile oluşturur.
# R8 bunların kurucularını silerse OCR release'te başlatılamaz.
-keep class com.google.mlkit.** { *; }
-keep class * implements com.google.firebase.components.ComponentRegistrar { *; }
