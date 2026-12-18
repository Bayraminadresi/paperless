import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset;

/// Açık kitapta bir sayfa; köşeler normalize, sıra: sol-üst, sağ-üst,
/// sağ-alt, sol-alt.
class BookPage {
  const BookPage(this.text, this.page);

  /// Yazı bloğu. Kareden kareye en az oynayan çerçeve; karşılaştırmada kullanılır.
  final List<Offset> text;

  /// Kenar boşluklarıyla sayfa; kırpmada kullanılır.
  final List<Offset> page;
}

/// Açık kitabın sayfalarını soldan sağa bulur. Kâğıt kenarına değil yazıya
/// bakar: arka plan kalabalıkken ve iki sayfa bitişikken de çalışır.
/// [gray] dik duran görüntü, uzun kenarı ~[bookDetectSize] piksel.
List<BookPage> detectBook(Uint8List gray, int width, int height) =>
    _BookDetector(gray, width, height).run();

const int bookDetectSize = 640;

const int _cell = 4;

/// Neredeyse dikey (x = at + slope·y) ya da yatay (y = at + slope·x) doğru.
class _Line {
  const _Line(this.at, this.slope);
  final double at, slope;
  double call(double t) => at + slope * t;
  _Line shift(double d) => _Line(at + d, slope);
}

class _BookDetector {
  _BookDetector(this.g, this.w, this.h) : cw = w ~/ _cell, ch = h ~/ _cell;

  final Uint8List g;
  final int w, h, cw, ch;
  late final Uint8List ink; // açık zeminde koyu ince çizgi: yazı
  late final Uint8List bright; // yerel kâğıt parlaklığı

  List<BookPage> run() {
    final pages = _pages();
    // Doku (halı, kumaş, gürültü) yazı gibi görünebilir; satır satır
    // dizilmediği için burada elenir.
    return pages.every((p) => _hasLines(p.text)) ? pages : const [];
  }

  /// Yazı satırlar hâlinde: satır boyunca mürekkep, aralarda boşluk.
  bool _hasLines(List<Offset> q) {
    final c = [for (final o in q) Offset(o.dx * w, o.dy * h)];
    final rows = math.max(
      20,
      (((c[3] - c[0]).distance + (c[2] - c[1]).distance) / 2).round(),
    );
    final profile = <int>[];
    for (var r = 0; r < rows; r++) {
      final v = (r + 0.5) / rows;
      final a = Offset.lerp(c[0], c[3], v)!, b = Offset.lerp(c[1], c[2], v)!;
      var n = 0;
      for (var k = 0; k < 80; k++) {
        final p = Offset.lerp(a, b, (k + 0.5) / 80)!;
        final x = p.dx.round(), y = p.dy.round();
        if (x >= 0 && y >= 0 && x < w && y < h) n += ink[y * w + x];
      }
      profile.add(n);
    }
    final sorted = [...profile]..sort();
    final full = sorted[(sorted.length * 0.8).floor()];
    if (full < 6) return false;
    final gaps = profile.where((n) => n <= full * 0.3).length;
    final lines = profile.where((n) => n >= full * 0.6).length;
    // Dokuda boşluk satırı az, mürekkepli satır çoktur.
    return gaps >= rows * 0.12 &&
        lines >= rows * 0.2 &&
        lines <= rows * 0.72 &&
        gaps + rows - lines >= rows * 0.55;
  }

  List<BookPage> _pages() {
    _findInk();
    final text = _textCells();
    final block = _mainBlock(text);
    if (block == null) return const [];
    final split = _findGutter(block);
    if (split == null) {
      final page = _fit(block, null, null);
      return page == null ? const [] : [_withMargins(page, null, null)];
    }
    final left = _fit(block, null, split), right = _fit(block, split, null);
    if (left == null || right == null) {
      final only = left ?? right;
      if (only == null) return const [];
      return [
        _withMargins(
          only,
          left == null ? split : null,
          left == null ? null : split,
        ),
      ];
    }
    // Yarısı boş sayfa, yanındaki dolu sayfanın boyunu alır.
    final l = _matchHeight(left, right, innerIsRight: true);
    final r = _matchHeight(right, left, innerIsRight: false);
    return [_withMargins(l, null, split), _withMargins(r, split, null)];
  }

  void _findInk() {
    const radius = 4;
    bright = _maxFilter(g, radius);
    ink = Uint8List(w * h);
    for (var i = 0; i < ink.length; i++) {
      final b = bright[i];
      if (b > 70 && (b - g[i]) * 100 > b * 14) ink[i] = 1;
    }
  }

  Uint8List _maxFilter(Uint8List src, int r) {
    final tmp = Uint8List(w * h), out = Uint8List(w * h);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        var m = 0;
        for (var k = math.max(0, x - r); k <= math.min(w - 1, x + r); k++) {
          if (src[y * w + k] > m) m = src[y * w + k];
        }
        tmp[y * w + x] = m;
      }
    }
    for (var y = 0; y < h; y++) {
      final a = math.max(0, y - r), b = math.min(h - 1, y + r);
      for (var x = 0; x < w; x++) {
        var m = 0;
        for (var k = a; k <= b; k++) {
          if (tmp[k * w + x] > m) m = tmp[k * w + x];
        }
        out[y * w + x] = m;
      }
    }
    return out;
  }

  /// Çevresinde yazı yoğunluğu olan hücreler.
  Uint8List _textCells() {
    final count = Float64List((cw + 1) * (ch + 1));
    final light = Float64List((cw + 1) * (ch + 1));
    final turns = Float64List((cw + 1) * (ch + 1));
    for (var cy = 0; cy < ch; cy++) {
      for (var cx = 0; cx < cw; cx++) {
        var n = 0, l = 0, t = 0;
        for (var y = cy * _cell; y < (cy + 1) * _cell; y++) {
          for (var x = cx * _cell; x < (cx + 1) * _cell; x++) {
            n += ink[y * w + x];
            l += bright[y * w + x];
            if (y > 0 && ink[y * w + x] != ink[(y - 1) * w + x]) t++;
          }
        }
        final i = (cy + 1) * (cw + 1) + cx + 1;
        count[i] = n + count[i - 1] + count[i - cw - 1] - count[i - cw - 2];
        turns[i] = t + turns[i - 1] + turns[i - cw - 1] - turns[i - cw - 2];
        light[i] = l + light[i - 1] + light[i - cw - 1] - light[i - cw - 2];
      }
    }
    final sorted = Uint8List.fromList(bright)..sort();
    final paper = sorted[(sorted.length * 0.85).toInt()];
    final out = Uint8List(cw * ch);
    for (var cy = 0; cy < ch; cy++) {
      for (var cx = 0; cx < cw; cx++) {
        final x0 = math.max(0, cx - 1), x1 = math.min(cw, cx + 2);
        final y0 = math.max(0, cy - 2), y1 = math.min(ch, cy + 3);
        double box(Float64List s) =>
            s[y1 * (cw + 1) + x1] -
            s[y0 * (cw + 1) + x1] -
            s[y1 * (cw + 1) + x0] +
            s[y0 * (cw + 1) + x0];
        final area = (x1 - x0) * (y1 - y0) * _cell * _cell;
        final density = box(count) / area, mean = box(light) / area;
        // Koyu zemin (ekran, klavye) parlaklıkta elenir; kablo ve parmak kenarı
        // satırlar gibi alt alta yinelenmediği için elenir.
        if (density > 0.07 &&
            density < 0.62 &&
            mean > paper * 0.66 &&
            box(turns) / area > 0.07) {
          out[cy * cw + cx] = 1;
        }
      }
    }
    return out;
  }

  /// En büyük yazı kümesi ve onunla aynı hizadaki büyük komşuları.
  Uint8List? _mainBlock(Uint8List text) {
    // Kablo, parmak kenarı gibi ince izleri at.
    final core = Uint8List(cw * ch);
    for (var y = 2; y < ch - 2; y++) {
      for (var x = 2; x < cw - 2; x++) {
        var n = 0;
        for (var dy = -2; dy <= 2; dy++) {
          for (var dx = -2; dx <= 2; dx++) {
            n += text[(y + dy) * cw + x + dx];
          }
        }
        if (n >= 17) core[y * cw + x] = 1;
      }
    }
    final label = Int32List(cw * ch);
    final blocks = <({int id, int area, int x0, int x1, int y0, int y1})>[];
    final stack = <int>[];
    for (var s = 0; s < core.length; s++) {
      if (core[s] == 0 || label[s] != 0) continue;
      final id = blocks.length + 1;
      var area = 0, x0 = cw, x1 = 0, y0 = ch, y1 = 0;
      label[s] = id;
      stack.add(s);
      while (stack.isNotEmpty) {
        final i = stack.removeLast();
        final x = i % cw, y = i ~/ cw;
        area++;
        x0 = math.min(x0, x);
        x1 = math.max(x1, x);
        y0 = math.min(y0, y);
        y1 = math.max(y1, y);
        // Paragraf arası boşluktan atla, yana daha az.
        for (var dy = -4; dy <= 4; dy++) {
          for (var dx = -2; dx <= 2; dx++) {
            final nx = x + dx, ny = y + dy;
            if (nx < 0 || ny < 0 || nx >= cw || ny >= ch) continue;
            final j = ny * cw + nx;
            if (core[j] == 1 && label[j] == 0) {
              label[j] = id;
              stack.add(j);
            }
          }
        }
      }
      blocks.add((id: id, area: area, x0: x0, x1: x1, y0: y0, y1: y1));
    }
    if (blocks.isEmpty) return null;
    blocks.sort((a, b) => b.area.compareTo(a.area));
    final main = blocks.first;
    if (main.area < cw * ch * 0.025) return null;
    final keep = {main.id};
    for (final b in blocks.skip(1)) {
      final overlap = math.min(main.y1, b.y1) - math.max(main.y0, b.y0) + 1;
      final gap = math.max(main.x0 - b.x1, b.x0 - main.x1);
      if (b.area > main.area * 0.06 &&
          overlap > (b.y1 - b.y0 + 1) * 0.6 &&
          gap < (main.x1 - main.x0) * 0.4) {
        keep.add(b.id);
      }
    }
    return Uint8List.fromList([
      for (final l in label) keep.contains(l) ? 1 : 0,
    ]);
  }

  (double, double, double, double) _bounds(Uint8List m) {
    var x0 = cw, x1 = 0, y0 = ch, y1 = 0;
    for (var i = 0; i < m.length; i++) {
      if (m[i] == 0) continue;
      x0 = math.min(x0, i % cw);
      x1 = math.max(x1, i % cw);
      y0 = math.min(y0, i ~/ cw);
      y1 = math.max(y1, i ~/ cw);
    }
    return (
      x0 * _cell.toDouble(),
      (x1 + 1) * _cell.toDouble(),
      y0 * _cell.toDouble(),
      (y1 + 1) * _cell.toDouble(),
    );
  }

  /// İki sayfanın arasındaki yazısız şerit; tek sayfaysa null.
  _Line? _findGutter(Uint8List block) {
    final (x0, x1, y0, y1) = _bounds(block);
    final bw = x1 - x0, bh = y1 - y0;
    if (bw < bh * 0.8) return null; // tek sayfa dik durur
    final mid = (y0 + y1) / 2;
    final band = math.max(2, (bw * 0.012).round());
    var total = 0, cells = 0;
    for (var y = y0.toInt(); y < y1; y += 2) {
      for (var x = x0.toInt(); x < x1; x += 2) {
        total += ink[math.min(h - 1, y) * w + math.min(w - 1, x)];
        cells++;
      }
    }
    final average = total / cells;
    final rows = <int>[for (var y = y0.toInt(); y < math.min(h, y1); y += 3) y];
    final sums = [for (final y in rows) _prefix(y)];
    var best = double.infinity;
    _Line? line;
    // Kıvrım satırlara diktir; eğimi yazının kendisinden gelir.
    final upright = -_lineTilt(x0, x1, y0, y1);
    for (var s = -4; s <= 4; s++) {
      final slope = upright + s * 0.0125;
      for (var c = x0 + bw * 0.28; c < x0 + bw * 0.72; c++) {
        var hits = 0;
        for (var i = 0; i < rows.length; i++) {
          final x = (c + slope * (rows[i] - mid)).round();
          final a = math.max(0, x - band), b = math.min(w, x + band + 1);
          if (a < b) hits += sums[i][b] - sums[i][a];
        }
        final off = ((c - x0) / bw - 0.5).abs();
        final cost =
            hits / (rows.length * (2 * band + 1)) / average +
            off * 0.8 +
            (slope - upright).abs() * 2;
        if (cost < best) {
          best = cost;
          line = _Line(c - slope * mid, slope);
        }
      }
    }
    return best < 0.62 ? line : null;
  }

  /// Satırların ortalama eğimi. Dört dikey şeritte ayrı ölçülür: sayfa
  /// kıvrımı iki yanda ters yönde eğdiği için ortalamada silinir.
  double _lineTilt(double x0, double x1, double y0, double y1) {
    final top = y0.toInt(), bottom = math.min(h, y1.toInt());
    final tilts = <double>[];
    for (var strip = 0; strip < 4; strip++) {
      final a = (x0 + (x1 - x0) * strip / 4).toInt();
      final b = math.min(w, (x0 + (x1 - x0) * (strip + 1) / 4).toInt());
      final mid = (a + b) / 2;
      var best = -1.0, tilt = 0.0;
      for (var s = -24; s <= 24; s++) {
        final slope = s * 0.0125;
        final bins = Int32List(bottom - top + 1);
        for (var x = a; x < b; x += 2) {
          final shift = (slope * (x - mid)).round();
          for (var y = top; y < bottom; y++) {
            if (ink[y * w + x] == 0) continue;
            final k = y - shift - top;
            if (k >= 0 && k < bins.length) bins[k]++;
          }
        }
        var sharp = 0.0;
        for (var i = 1; i < bins.length; i++) {
          final d = bins[i] - bins[i - 1];
          sharp += d * d;
        }
        if (sharp > best) {
          best = sharp;
          tilt = slope;
        }
      }
      tilts.add(tilt);
    }
    return tilts.reduce((a, b) => a + b) / tilts.length;
  }

  Int32List _prefix(int y) {
    final out = Int32List(w + 1);
    for (var x = 0; x < w; x++) {
      out[x + 1] = out[x] + ink[y * w + x];
    }
    return out;
  }

  /// [from] ile [to] arasındaki yazının dört kenarı. Kıvrım tarafında kenar
  /// kıvrımın kendisidir; ötekiler kıvrıma paralel ya da dik olmaya yatkındır.
  _Sides? _fit(Uint8List block, _Line? from, _Line? to) {
    final left = <(double, double)>[], right = <(double, double)>[];
    final columns = <int, (double, double)>{};
    var area = 0;
    for (var cy = 0; cy < ch; cy++) {
      final y = (cy + 0.5) * _cell;
      double? first, last;
      for (var cx = 0; cx < cw; cx++) {
        final x = (cx + 0.5) * _cell;
        if (block[cy * cw + cx] == 0 ||
            (from != null && x < from(y)) ||
            (to != null && x > to(y))) {
          continue;
        }
        area++;
        first ??= x - _cell / 2;
        last = x + _cell / 2;
        final c = columns[cx];
        columns[cx] = (c?.$1 ?? y - _cell / 2, y + _cell / 2);
      }
      if (first != null) {
        left.add((y, first));
        right.add((y, last!));
      }
    }
    if (area < cw * ch * 0.012 || left.length < 8 || columns.length < 8) {
      return null;
    }
    final tilt = (from ?? to)?.slope ?? 0;
    return _Sides(
      left: from ?? _support(left, -1, tilt),
      right: to ?? _support(right, 1, tilt),
      top: _support(
        [for (final e in columns.entries) ((e.key + 0.5) * _cell, e.value.$1)],
        -1,
        -tilt,
      ),
      bottom: _support(
        [for (final e in columns.entries) ((e.key + 0.5) * _cell, e.value.$2)],
        1,
        -tilt,
      ),
    );
  }

  /// Noktaları dışarıdan ([sign] yönünden) saran en sıkı doğru; uçtaki birkaç
  /// aykırı nokta sayılmaz. Girintili satırlar içeride kalır.
  static _Line _support(
    List<(double, double)> points,
    int sign,
    double expected,
  ) {
    var best = double.infinity;
    var line = const _Line(0, 0);
    final rest = Float64List(points.length);
    final mean = points.fold<double>(0, (s, p) => s + p.$1) / points.length;
    for (var s = -24; s <= 24; s++) {
      final slope = s * 0.0125;
      var sum = 0.0;
      for (var i = 0; i < rest.length; i++) {
        rest[i] = sign * (points[i].$2 - slope * (points[i].$1 - mean));
        sum += rest[i];
      }
      rest.sort();
      final edge = rest[((rest.length - 1) * 0.92).round()];
      final slack = edge - sum / rest.length + (slope - expected).abs() * 60;
      if (slack < best) {
        best = slack;
        line = _Line(sign * edge - slope * mean, slope);
      }
    }
    return line;
  }

  _Sides _matchHeight(_Sides page, _Sides other, {required bool innerIsRight}) {
    final own = page.corners, ref = other.corners;
    final ownH = (own[3].dy - own[0].dy + own[2].dy - own[1].dy) / 2;
    final refH = (ref[3].dy - ref[0].dy + ref[2].dy - ref[1].dy) / 2;
    if (ownH > refH * 0.85) return page;
    // Kısa bloğun eğimi güvenilmez; yandaki sayfanın kenarı uzatılır.
    final x = innerIsRight ? own[1].dx : own[0].dx;
    _Line extend(_Line side) {
      final tilt = -(innerIsRight ? page.right : page.left).slope;
      return _Line(side(x) - tilt * x, tilt);
    }

    return _Sides(
      left: page.left,
      right: page.right,
      top: page.top(x) > other.top(x) ? extend(other.top) : page.top,
      bottom: page.bottom(x) < other.bottom(x)
          ? extend(other.bottom)
          : page.bottom,
    );
  }

  BookPage _withMargins(_Sides text, _Line? leftLimit, _Line? rightLimit) {
    final c = text.corners;
    final width = ((c[1] - c[0]).distance + (c[2] - c[3]).distance) / 2;
    final height = ((c[3] - c[0]).distance + (c[2] - c[1]).distance) / 2;
    final samples = <int>[];
    for (var i = 1; i < 10; i++) {
      for (var j = 1; j < 10; j++) {
        final a = Offset.lerp(c[0], c[1], i / 10)!;
        final b = Offset.lerp(c[3], c[2], i / 10)!;
        final p = Offset.lerp(a, b, j / 10)!;
        samples.add(_at(bright, p.dx, p.dy));
      }
    }
    samples.sort();
    final paper = samples[samples.length ~/ 2];

    /// Kenarı kâğıt bitene kadar dışarı iter.
    _Line grow(
      _Line side,
      bool vertical,
      int sign,
      double t0,
      double t1,
      double limit,
    ) {
      var d = 0.0;
      while (d < limit) {
        final next = d + 2;
        final v = <int>[];
        for (var i = 1; i < 12; i++) {
          final t = t0 + (t1 - t0) * i / 12;
          final q = side(t) + sign * next;
          v.add(vertical ? _at(g, q, t) : _at(g, t, q));
        }
        v.sort();
        if (v[v.length ~/ 2] < paper * 0.78) break;
        d = next;
      }
      return side.shift(sign * d);
    }

    final page = _Sides(
      left:
          leftLimit ??
          grow(text.left, true, -1, c[0].dy, c[3].dy, width * 0.16),
      right:
          rightLimit ??
          grow(text.right, true, 1, c[1].dy, c[2].dy, width * 0.16),
      top: grow(text.top, false, -1, c[0].dx, c[1].dx, height * 0.11),
      bottom: grow(text.bottom, false, 1, c[3].dx, c[2].dx, height * 0.11),
    );
    List<Offset> norm(List<Offset> q) => [
      for (final o in q)
        Offset((o.dx / w).clamp(0.0, 1.0), (o.dy / h).clamp(0.0, 1.0)),
    ];
    return BookPage(norm(c), norm(page.corners));
  }

  int _at(Uint8List m, double x, double y) {
    final px = x.round(), py = y.round();
    if (px < 0 || py < 0 || px >= w || py >= h) return 0;
    return m[py * w + px];
  }
}

class _Sides {
  _Sides({
    required this.left,
    required this.right,
    required this.top,
    required this.bottom,
  });

  final _Line left, right, top, bottom;

  late final List<Offset> corners = [
    _cross(left, top),
    _cross(right, top),
    _cross(right, bottom),
    _cross(left, bottom),
  ];

  static Offset _cross(_Line v, _Line u) {
    final y = (u.at + u.slope * v.at) / (1 - u.slope * v.slope);
    return Offset(v(y), y);
  }
}
