import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset;

/// İki sayfa özetinin benzerliği; 0 (farklı) – 1 (aynı).
class PageMatch {
  const PageMatch(this.overall, this.weakest);

  /// En kötü çeyrek atılmış ortalama: sayfanın ucundaki el sonucu bozmaz.
  final double overall;

  /// En zayıf ikinci blok: aynı formun farklı doldurulmuş hâlinde düşer.
  final double weakest;

  // Eşikler basılı sayfa kareleriyle ayarlandı. overall: aynı sayfa en az 0.81
  // (el dahil), farklı metin en çok 0.74. weakest: aynı sayfa en az 0.75 (elsiz),
  // farklı doldurulmuş form en çok 0.63.
  bool get looksSame => overall >= 0.78;
  bool get isSame => looksSame && weakest >= 0.7;
  bool get isDifferent => overall < 0.6;

  /// Art arda iki kare: sayfa duruyor, üstünde el gezmiyor.
  bool get isStill => looksSame && weakest >= 0.6;

  /// Fotoğraf ile canlı kare: köşeler ayrı bulunduğu için biraz pay var.
  bool get isSameShot => overall >= 0.72;
}

/// Sayfanın küçük, ışıktan arındırılmış özeti. İki karenin aynı sayfayı
/// gösterip göstermediğini cihazda, model kullanmadan söyler.
class PageSignature {
  PageSignature._(this._v);

  static const int _size = 192;
  static const int _margin = 10;
  static const int _blockCount = 4;
  static const int _block = (_size - 2 * _margin) ~/ _blockCount;

  /// Bundan düz blok boş sayılır (yerel ortalamaya göre kontrast).
  static const double _blankContrast = 0.02;

  final Float32List _v;

  /// Gri görüntüdeki [quad] (normalize, dört köşe) içini düzleyip özetler.
  static PageSignature fromLuma(
    Uint8List luma,
    int width,
    int height,
    int stride,
    List<Offset> quad,
  ) {
    final x = [for (final o in quad) o.dx * (width - 1)];
    final y = [for (final o in quad) o.dy * (height - 1)];

    // Birim kareden dörtgene perspektif dönüşümü.
    final dx1 = x[1] - x[2], dx2 = x[3] - x[2];
    final dy1 = y[1] - y[2], dy2 = y[3] - y[2];
    final sx = x[0] - x[1] + x[2] - x[3];
    final sy = y[0] - y[1] + y[2] - y[3];
    final det = dx1 * dy2 - dx2 * dy1;
    final g = det == 0 ? 0.0 : (sx * dy2 - dx2 * sy) / det;
    final h = det == 0 ? 0.0 : (dx1 * sy - sx * dy1) / det;
    final a = x[1] - x[0] + g * x[1], b = x[3] - x[0] + h * x[3];
    final d = y[1] - y[0] + g * y[1], e = y[3] - y[0] + h * y[3];

    // Her hücre 2×2 örneğin ortalaması (ince yazıda örtüşme hatası olmasın).
    const n = _size, sub = 2, step = 1 / (n * sub);
    final x0 = x[0] + 0.5, y0 = y[0] + 0.5;
    final maxX = width - 1, maxY = height - 1;
    final cells = Float32List(n * n);
    for (var r = 0; r < n * sub; r++) {
      final v = (r + 0.5) * step;
      final row = (r ~/ sub) * n;
      for (var c = 0; c < n * sub; c++) {
        final u = (c + 0.5) * step;
        final w = 1 / (g * u + h * v + 1);
        var px = ((a * u + b * v + x0) * w).toInt();
        var py = ((d * u + e * v + y0) * w).toInt();
        if (px < 0) px = 0;
        if (px > maxX) px = maxX;
        if (py < 0) py = 0;
        if (py > maxY) py = maxY;
        cells[row + c ~/ sub] += luma[py * stride + px];
      }
    }
    for (var i = 0; i < cells.length; i++) {
      cells[i] /= sub * sub;
    }

    // Yerel ortalamaya bölmek gölgeyi ve ışık farkını siler.
    final mean = _boxMean(cells, 13);
    for (var i = 0; i < cells.length; i++) {
      cells[i] = (cells[i] - mean[i]) / (mean[i] + 8);
    }
    return PageSignature._(_boxMean(cells, 1));
  }

  /// [luma] içindeki [quad]'ı bu sayfanın üstüne oturtmaya çalışarak
  /// karşılaştırır: köşeler iki karede biraz farklı bulunsa da sayfa tanınır.
  PageMatch matchIn(
    Uint8List luma,
    int width,
    int height,
    List<Offset> quad, {
    PageSignature? first,
  }) {
    var current = first ?? fromLuma(luma, width, height, width, quad);
    var best = compare(current);
    var q = quad;
    for (var i = 0; i < 3 && !best.looksSame; i++) {
      final unit = _align(current);
      if (unit == null) break;
      q = [for (final o in unit) _project(q, o)];
      current = fromLuma(luma, width, height, width, q);
      final m = compare(current);
      if (m.overall > best.overall) best = m;
    }
    return best;
  }

  /// Blok kaymalarından [other]'daki karşılık gelen köşeler (birim karede).
  List<Offset>? _align(PageSignature other) {
    const reach = _margin + 6;
    final from = <Offset>[], to = <Offset>[];
    for (var r = 0; r < _blockCount; r++) {
      for (var c = 0; c < _blockCount; c++) {
        final top = _margin + r * _block, left = _margin + c * _block;
        if (_contrast(_v, top, left) < _blankContrast) continue;
        var best = 0.0, bx = 0, by = 0;
        for (var dy = -reach; dy <= reach; dy++) {
          if (top + dy < 0 || top + dy + _block > _size) continue;
          for (var dx = -reach; dx <= reach; dx += 2) {
            if (left + dx < 0 || left + dx + _block > _size) continue;
            final s = _correlation(other._v, top, left, dx, dy, 2);
            if (s > best) {
              best = s;
              bx = dx;
              by = dy;
            }
          }
        }
        if (best < 0.3) continue;
        final center = Offset(left + _block / 2, top + _block / 2);
        from.add(center / _size.toDouble());
        to.add(
          (center + Offset(bx.toDouble(), by.toDouble())) / _size.toDouble(),
        );
      }
    }
    if (from.length < 5) return null;

    // Üçer üçer dene, en çok bloğun uyduğu dönüşümü seç; yanlış satıra
    // oturan bloklar böylece dışarıda kalır.
    List<double>? model;
    var most = 0;
    final n = from.length;
    for (var i = 0; i < n; i++) {
      for (var j = i + 1; j < n; j++) {
        for (var k = j + 1; k < n; k++) {
          final m = _affine([from[i], from[j], from[k]], [to[i], to[j], to[k]]);
          if (m == null || !_plausible(m)) continue;
          var fits = 0;
          for (var t = 0; t < n; t++) {
            if ((_apply(m, from[t]) - to[t]).distance < 0.016) fits++;
          }
          if (fits > most) {
            most = fits;
            model = m;
          }
        }
      }
    }
    if (model == null || most < 5) return null;
    final good = [
      for (var t = 0; t < n; t++)
        if ((_apply(model, from[t]) - to[t]).distance < 0.016) t,
    ];
    final fine =
        _affine(
          [for (final t in good) from[t]],
          [for (final t in good) to[t]],
        ) ??
        model;
    return [
      for (final o in const [
        Offset(0, 0),
        Offset(1, 0),
        Offset(1, 1),
        Offset(0, 1),
      ])
        _apply(fine, o),
    ];
  }

  static bool _plausible(List<double> m) =>
      (m[0] - 1).abs() < 0.25 &&
      (m[4] - 1).abs() < 0.25 &&
      m[1].abs() < 0.2 &&
      m[3].abs() < 0.2;

  static Offset _apply(List<double> m, Offset p) => Offset(
    m[0] * p.dx + m[1] * p.dy + m[2],
    m[3] * p.dx + m[4] * p.dy + m[5],
  );

  /// En küçük kareler afin dönüşümü.
  static List<double>? _affine(List<Offset> from, List<Offset> to) {
    var mx = 0.0, my = 0.0, ux = 0.0, uy = 0.0;
    final n = from.length;
    for (var i = 0; i < n; i++) {
      mx += from[i].dx / n;
      my += from[i].dy / n;
      ux += to[i].dx / n;
      uy += to[i].dy / n;
    }
    var xx = 0.0, xy = 0.0, yy = 0.0;
    var ax = 0.0, ay = 0.0, bx = 0.0, by = 0.0;
    for (var i = 0; i < n; i++) {
      final x = from[i].dx - mx, y = from[i].dy - my;
      final u = to[i].dx - ux, v = to[i].dy - uy;
      xx += x * x;
      xy += x * y;
      yy += y * y;
      ax += x * u;
      ay += y * u;
      bx += x * v;
      by += y * v;
    }
    final det = xx * yy - xy * xy;
    if (det < 1e-4) return null;
    final a = (ax * yy - ay * xy) / det, b = (ay * xx - ax * xy) / det;
    final c = (bx * yy - by * xy) / det, d = (by * xx - bx * xy) / det;
    return [a, b, ux - a * mx - b * my, c, d, uy - c * mx - d * my];
  }

  /// Birim karedeki [p]'nin [q] dörtgenindeki yeri.
  static Offset _project(List<Offset> q, Offset p) {
    final d1 = q[1] - q[2], d2 = q[3] - q[2], s = q[0] - q[1] + q[2] - q[3];
    final det = d1.dx * d2.dy - d2.dx * d1.dy;
    if (det == 0) return q[0];
    final g = (s.dx * d2.dy - d2.dx * s.dy) / det;
    final h = (d1.dx * s.dy - s.dx * d1.dy) / det;
    final a = q[1] - q[0] + q[1] * g, b = q[3] - q[0] + q[3] * h;
    return (a * p.dx + b * p.dy + q[0]) / (g * p.dx + h * p.dy + 1);
  }

  static Float32List _boxMean(Float32List src, int radius) {
    const n = _size;
    final sum = Float64List((n + 1) * (n + 1));
    for (var r = 0; r < n; r++) {
      var line = 0.0;
      for (var c = 0; c < n; c++) {
        line += src[r * n + c];
        sum[(r + 1) * (n + 1) + c + 1] = sum[r * (n + 1) + c + 1] + line;
      }
    }
    final out = Float32List(n * n);
    for (var r = 0; r < n; r++) {
      final r0 = math.max(0, r - radius), r1 = math.min(n, r + radius + 1);
      for (var c = 0; c < n; c++) {
        final c0 = math.max(0, c - radius), c1 = math.min(n, c + radius + 1);
        final s =
            sum[r1 * (n + 1) + c1] -
            sum[r0 * (n + 1) + c1] -
            sum[r1 * (n + 1) + c0] +
            sum[r0 * (n + 1) + c0];
        out[r * n + c] = s / ((r1 - r0) * (c1 - c0));
      }
    }
    return out;
  }

  /// Sayfa bloklara bölünür, her blok küçük kaymalarla aranır.
  PageMatch compare(PageSignature other) {
    final scores = <double>[];
    for (var r = 0; r < _blockCount; r++) {
      for (var c = 0; c < _blockCount; c++) {
        final s = _blockScore(
          other,
          _margin + r * _block,
          _margin + c * _block,
        );
        if (s != null) scores.add(s);
      }
    }
    if (scores.length < 2) return const PageMatch(1, 1); // iki sayfa da boş
    scores.sort((a, b) => b.compareTo(a));
    final keep = (scores.length * 0.75).ceil();
    var total = 0.0;
    for (var i = 0; i < keep; i++) {
      total += scores[i];
    }
    return PageMatch(total / keep, scores[scores.length - 2]);
  }

  /// Bloğun en iyi normalize korelasyonu; iki tarafta da boşsa null.
  double? _blockScore(PageSignature other, int top, int left) {
    final a = _contrast(_v, top, left), b = _contrast(other._v, top, left);
    if (a < _blankContrast || b < _blankContrast) {
      // Sınırdaki soluk blok karar vermesin; yalnız belirgin fark sayılır.
      return math.max(a, b) < 2 * _blankContrast ? null : 0;
    }

    // Önce kaba arama (her ikinci kayma ve hücre), sonra çevresinde ince arama.
    var best = -1.0, bestDx = 0, bestDy = 0;
    for (var dy = -5; dy <= 5; dy += 2) {
      for (var dx = -5; dx <= 5; dx += 2) {
        final s = _correlation(other._v, top, left, dx, dy, 2);
        if (s > best) {
          best = s;
          bestDx = dx;
          bestDy = dy;
        }
      }
    }
    best = 0;
    for (var dy = bestDy - 1; dy <= bestDy + 1; dy++) {
      for (var dx = bestDx - 1; dx <= bestDx + 1; dx++) {
        best = math.max(best, _correlation(other._v, top, left, dx, dy, 1));
      }
    }
    return best;
  }

  static double _contrast(Float32List v, int top, int left) {
    var sum = 0.0, sq = 0.0;
    for (var r = top; r < top + _block; r++) {
      for (var i = r * _size + left; i < r * _size + left + _block; i++) {
        sum += v[i];
        sq += v[i] * v[i];
      }
    }
    const count = _block * _block;
    return math.sqrt(math.max(0, sq / count - (sum / count) * (sum / count)));
  }

  double _correlation(
    Float32List b,
    int top,
    int left,
    int dx,
    int dy,
    int step,
  ) {
    final a = _v;
    var n = 0;
    var sumA = 0.0, sumB = 0.0, sqA = 0.0, sqB = 0.0, cross = 0.0;
    for (var r = top; r < top + _block; r += step) {
      var i = r * _size + left;
      var j = (r + dy) * _size + left + dx;
      for (final end = i + _block; i < end; i += step, j += step) {
        final p = a[i], q = b[j];
        sumA += p;
        sumB += q;
        sqA += p * p;
        sqB += q * q;
        cross += p * q;
        n++;
      }
    }
    final varA = sqA - sumA * sumA / n, varB = sqB - sumB * sumB / n;
    if (varA <= 0 || varB <= 0) return 0;
    return (cross - sumA * sumB / n) / math.sqrt(varA * varB);
  }
}
