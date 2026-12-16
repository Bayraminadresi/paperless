import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

/// Uzun kenarı 1600 piksele küçültülmüş sayfada okunaklılık sınırı: net yazı
/// ~0.50, hafif yumuşak ama okunur ~0.36, okunmaz bulanık ya da kaymış ≤0.23.
const double minSharpness = 0.26;

/// Kırpılmış sayfanın netliği (0–1), içerikten bağımsız: her küçük karede en
/// dik tek piksellik geçişin, aynı yöndeki 8 piksellik geçişe oranı. Net
/// kenarda 1'e yakındır, odaksız ya da (tek yönde bile) kaymış görüntüde düşer.
/// Belirgin kenarı olmayan (boş) sayfada ölçülecek bir şey yoktur; 1 döner.
double sharpness(Uint8List gray, int width, int height) {
  const tile = 32, reach = 4;
  const minContrast = 45;
  final across = <double>[], down = <double>[];

  double? ratio(int top, int left, int step) {
    var near = 0, far = 0;
    for (var r = top; r < top + tile; r++) {
      for (var i = r * width + left; i < r * width + left + tile; i++) {
        final f = (gray[i + reach * step] - gray[i - reach * step]).abs();
        if (f > far) far = f;
        final n = (gray[i] - gray[i - step]).abs();
        if (n > near) near = n;
      }
    }
    return far < minContrast ? null : math.min(1, near / far);
  }

  for (var top = reach; top + tile + reach < height; top += tile) {
    for (var left = reach; left + tile + reach < width; left += tile) {
      final x = ratio(top, left, 1), y = ratio(top, left, width);
      if (x != null) across.add(x);
      if (y != null) down.add(y);
    }
  }
  return math.min(_median(across), _median(down));
}

/// [sharpness], arayüzü bekletmeden. Ayrı işlev olması gerekir: çağıran bir
/// State'in içinden açılan closure, State'i de isolate'e taşımaya çalışır.
Future<double> sharpnessInBackground(Uint8List gray, int width, int height) =>
    Isolate.run(() => sharpness(gray, width, height));

double _median(List<double> v) {
  if (v.length < 8) return 1;
  v.sort();
  return v[v.length ~/ 2];
}
