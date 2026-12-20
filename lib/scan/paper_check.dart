import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset;

/// Bulunan dörtgen gerçekten kâğıt mı? Kenar arama, masadaki dağınık
/// çizgilerden de dört köşe çıkarabilir; kâğıdın iki özelliği bunu ayırır:
/// kenarları boydan boya belirgindir ve içi çoğunlukla aynı açık renktir.
/// [gray] bulanıklaştırılmış küçük görüntü, [quad] piksel köşeleri (sıralı).
///
/// [darkerInside] true ise kâğıt masadan koyu da olabilir: açık renkli
/// (beyaz, bej) masada kâğıt masadan parlak değildir, kenarı yine de boydan
/// boya aynı yönde belirgindir. Bu durumda içi yeterince açık olmalıdır ki
/// gri bir nesne (dizüstü, kutu) kâğıt sayılmasın.
bool looksLikePaper(
  Uint8List gray,
  int width,
  int height,
  List<Offset> quad, {
  bool darkerInside = false,
}) {
  int? at(Offset p) {
    final x = p.dx.round(), y = p.dy.round();
    if (x < 0 || y < 0 || x >= width || y >= height) return null;
    return gray[y * width + x];
  }

  final center = (quad[0] + quad[1] + quad[2] + quad[3]) / 4;
  var sides = 0, sharp = 0, darkSides = 0;
  for (var i = 0; i < 4; i++) {
    final a = quad[i], b = quad[(i + 1) % 4];
    final t = b - a;
    if (t.distance < 5) return false;
    var n = Offset(-t.dy, t.dx) / t.distance;
    final toCenter = center - a;
    if (toCenter.dx * n.dx + toCenter.dy * n.dy < 0) n = -n;
    var counted = 0, strong = 0, dark = 0;
    for (var k = 0; k < 30; k++) {
      final p = a + t * (0.1 + 0.8 * k / 29);
      final inside = at(p + n * 3), outside = at(p - n * 3);
      if (inside == null || outside == null) continue;
      counted++;
      // Kâğıt, kenarın dışından açıktır (açık masada koyu da olabilir).
      if (inside - outside >= 10) strong++;
      if (outside - inside >= 10) dark++;
    }
    // Görüntünün dışına taşan kenar karar vermez.
    if (counted < 15) continue;
    sides++;
    if (strong >= counted * 0.6) {
      sharp++;
    } else if (darkerInside && dark >= counted * 0.6) {
      sharp++;
      darkSides++;
    }
  }
  if (sides < 2 || sharp < math.max(2, sides - 1)) return false;

  // İçinin çoğu aynı açık renk: yazı ve gölge az yer tutar.
  final values = <int>[];
  for (var r = 0; r < 16; r++) {
    for (var c = 0; c < 16; c++) {
      final u = 0.08 + 0.84 * c / 15, v = 0.08 + 0.84 * r / 15;
      final top = Offset.lerp(quad[0], quad[1], u)!;
      final bottom = Offset.lerp(quad[3], quad[2], u)!;
      final value = at(Offset.lerp(top, bottom, v)!);
      if (value != null) values.add(value);
    }
  }
  if (values.length < 64) return false;
  values.sort();
  final bright = values[(values.length * 0.9).floor() - 1];
  if (bright < (darkSides > 0 ? 150 : 70)) return false;
  final paper = values.where((v) => v >= bright * 0.8).length;
  return paper >= values.length * 0.6;
}
