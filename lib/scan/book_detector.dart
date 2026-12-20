import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset;

import 'paper_check.dart';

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
/// [gray] dik duran görüntü, her boyutta olabilir.
///
/// Önce beyaz kâğıt bölgesi aranır: kitabın sınırı onun kenarı, sayfaların
/// ayrımı ortadaki kıvrım çizgisidir. Olmazsa sayfalar yazıdan bulunur.
List<BookPage> detectBook(Uint8List gray, int width, int height) {
  // Beyaz bölge alan ortalamasıyla küçültülmüş görüntüde daha düzgün çıkar;
  // yazı yolu ise 2×2 ortalamayla ayarlandı.
  final smooth = _resample(gray, width, height, 0, 0, width, height);
  final white = _BookDetector(
    smooth.bytes,
    smooth.width,
    smooth.height,
  ).whitePages();
  if (white != null && white.length == 2) return white;
  // Küçük ve bulanık yazı yumuşak görüntüde daha iyi seçilir; orada bulunan
  // kitap yalnız dış sınırı beyaz kâğıda benziyorsa alınır.
  final soft = _BookDetector(smooth.bytes, smooth.width, smooth.height);
  final found = soft.run();
  if (found.length == 2 && soft.outlineIsPaper(found)) return found;
  final small = _shrink(gray, width, height);
  final text = _BookDetector(small.bytes, small.width, small.height).run();
  // Açık renkli masada beyaz bölge kâğıttan ayrılmayabilir.
  return white != null && white.length >= text.length ? white : text;
}

/// [x0, y0]–[x1, y1] bölgesini uzun kenarı [bookDetectSize] olacak biçimde
/// örnekler (küçültürken alan ortalaması, büyütürken çift doğrusal).
({Uint8List bytes, int width, int height}) _resample(
  Uint8List src,
  int width,
  int height,
  int x0,
  int y0,
  int x1,
  int y1,
) {
  final bw = x1 - x0, bh = y1 - y0;
  final k = math.max(bw, bh) / bookDetectSize;
  final w = math.max(1, (bw / k).round()), h = math.max(1, (bh / k).round());
  final out = Uint8List(w * h);
  final step = math.max(1, k.floor());
  for (var y = 0; y < h; y++) {
    final fy = y0 + (y + 0.5) * k - 0.5;
    for (var x = 0; x < w; x++) {
      final fx = x0 + (x + 0.5) * k - 0.5;
      if (k > 1.5) {
        // Küçültme: k×k kutunun ortalaması (seyrek örnek).
        var sum = 0, n = 0;
        final ax = math.max(0, (fx - k / 2).round());
        final ay = math.max(0, (fy - k / 2).round());
        final bx = math.min(width, (fx + k / 2).round());
        final by = math.min(height, (fy + k / 2).round());
        for (var yy = ay; yy < by; yy += step ~/ 2 + 1) {
          for (var xx = ax; xx < bx; xx += step ~/ 2 + 1) {
            sum += src[yy * width + xx];
            n++;
          }
        }
        out[y * w + x] = n == 0 ? 0 : sum ~/ n;
        continue;
      }
      final cx = fx.clamp(0.0, width - 1.0), cy = fy.clamp(0.0, height - 1.0);
      final ix = cx.floor(), iy = cy.floor();
      final jx = math.min(width - 1, ix + 1), jy = math.min(height - 1, iy + 1);
      final tx = cx - ix, ty = cy - iy;
      final top = src[iy * width + ix] * (1 - tx) + src[iy * width + jx] * tx;
      final bottom =
          src[jy * width + ix] * (1 - tx) + src[jy * width + jx] * tx;
      out[y * w + x] = (top * (1 - ty) + bottom * ty).round();
    }
  }
  return (bytes: out, width: w, height: h);
}

/// Uzun kenarı [bookDetectSize] olacak biçimde küçültür (2×2 ortalama).
({Uint8List bytes, int width, int height}) _shrink(
  Uint8List src,
  int width,
  int height,
) {
  final k = math.max(1.0, math.max(width, height) / bookDetectSize);
  final w = (width / k).floor(), h = (height / k).floor();
  final out = Uint8List(w * h);
  final half = k > 1.2 ? (k / 2).round() : 0;
  for (var y = 0; y < h; y++) {
    final sy = (y * k).toInt(), y2 = math.min(height - 1, sy + half);
    for (var x = 0; x < w; x++) {
      final sx = (x * k).toInt(), x2 = math.min(width - 1, sx + half);
      out[y * w + x] =
          (src[sy * width + sx] +
              src[sy * width + x2] +
              src[y2 * width + sx] +
              src[y2 * width + x2]) >>
          2;
    }
  }
  return (bytes: out, width: w, height: h);
}

int _otsu(List<int> hist, int total) {
  var sum = 0.0;
  for (var i = 0; i < 256; i++) {
    sum += i * hist[i];
  }
  var sumB = 0.0, wB = 0, best = 0.0, t = 128;
  for (var i = 0; i < 256; i++) {
    wB += hist[i];
    if (wB == 0) continue;
    final wF = total - wB;
    if (wF == 0) break;
    sumB += i * hist[i];
    final mB = sumB / wB, mF = (sum - sumB) / wF;
    final between = wB * wF * (mB - mF) * (mB - mF);
    if (between > best) {
      best = between;
      t = i;
    }
  }
  return t;
}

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
  bool _foldFound = false;
  (double, double)? _foldSpan;

  /// Sayfaları yazıdan bulur.
  List<BookPage> run() {
    _findInk();
    final pages = _pages();
    // Doku (halı, kumaş, gürültü) yazı gibi görünebilir; satır satır
    // dizilmediği için burada elenir. Kıvrım bulunduysa resimli bir sayfa
    // yeter ki yanındaki sayfada yazı olsun.
    final ok = _foldFound
        ? pages.any((p) => _hasLines(p.text))
        : pages.every((p) => _hasLines(p.text));
    return ok ? pages : const [];
  }

  /// Sayfaların dış sınırı beyaz kâğıda benziyor mu?
  bool outlineIsPaper(List<BookPage> pages) {
    final a = pages.first.page, b = pages.last.page;
    return looksLikePaper(bright, w, h, [
      for (final o in [a[0], b[1], b[2], a[3]]) Offset(o.dx * w, o.dy * h),
    ]);
  }

  /// Sayfaları beyaz kâğıt bölgesinden bulur; olmazsa null.
  List<BookPage>? whitePages() {
    _findInk();
    return _whitePages();
  }

  /// Görüntünün beyaz (kâğıt) bölgesinden açık kitap. Kâğıt masadan açık
  /// olduğu sürece en kararlı yoldur: kenarlar yazıya değil kâğıda bağlıdır.
  List<BookPage>? _whitePages() {
    // Parlaklık haritası yazıyı kâğıt rengiyle doldurur; Otsu açığı ayırır.
    const c = _cell;
    final hist = List<int>.filled(256, 0);
    final cellMean = Uint8List(cw * ch);
    for (var cy = 0; cy < ch; cy++) {
      for (var cx = 0; cx < cw; cx++) {
        var sum = 0;
        for (var y = cy * c; y < cy * c + c; y++) {
          for (var x = cx * c; x < cx * c + c; x++) {
            sum += bright[y * w + x];
          }
        }
        final m = sum ~/ (c * c);
        cellMean[cy * cw + cx] = m;
        hist[m]++;
      }
    }
    final t = _otsu(hist, cw * ch);
    final white = Uint8List(cw * ch);
    for (var i = 0; i < white.length; i++) {
      if (cellMean[i] > t) white[i] = 1;
    }
    // İnce açık şeyleri (kablo, tuş) at: 5×5 komşuluğun çoğu beyaz olmalı.
    final solid = Uint8List(cw * ch);
    for (var y = 2; y < ch - 2; y++) {
      for (var x = 2; x < cw - 2; x++) {
        var n = 0;
        for (var dy = -2; dy <= 2; dy++) {
          for (var dx = -2; dx <= 2; dx++) {
            n += white[(y + dy) * cw + x + dx];
          }
        }
        if (n >= 20) solid[y * cw + x] = 1;
      }
    }
    final label = Int32List(cw * ch);
    final parts = <({int id, int area, int x0, int x1, int y0, int y1})>[];
    var id = 0;
    final stack = <int>[];
    for (var s0 = 0; s0 < solid.length; s0++) {
      if (solid[s0] == 0 || label[s0] != 0) continue;
      id++;
      var area = 0, ax = cw, bx = 0, ay = ch, by = 0;
      label[s0] = id;
      stack.add(s0);
      while (stack.isNotEmpty) {
        final i = stack.removeLast();
        area++;
        final x = i % cw, y = i ~/ cw;
        ax = math.min(ax, x);
        bx = math.max(bx, x);
        ay = math.min(ay, y);
        by = math.max(by, y);
        for (final j in [
          if (x > 0) i - 1,
          if (x < cw - 1) i + 1,
          if (y > 0) i - cw,
          if (y < ch - 1) i + cw,
        ]) {
          if (solid[j] == 1 && label[j] == 0) {
            label[j] = id;
            stack.add(j);
          }
        }
      }
      parts.add((id: id, area: area, x0: ax, x1: bx, y0: ay, y1: by));
    }
    if (parts.isEmpty) return null;
    parts.sort((a, b) => b.area.compareTo(a.area));
    final main = parts.first;
    // Koyu kıvrım gölgesi beyazı ikiye bölebilir: yanındaki, aynı boydaki
    // ikinci sayfa da kitaba katılır.
    final ids = {main.id};
    var bestArea = main.area;
    for (final p in parts.skip(1).take(3)) {
      final overlap = math.min(main.y1, p.y1) - math.max(main.y0, p.y0);
      final gap = math.max(p.x0 - main.x1, main.x0 - p.x1);
      final mh = main.y1 - main.y0, ph = p.y1 - p.y0;
      if (p.area > main.area * 0.3 &&
          overlap > math.max(mh, ph) * 0.75 &&
          (mh - ph).abs() < math.max(mh, ph) * 0.25 &&
          gap < (main.x1 - main.x0) * 0.15) {
        ids.add(p.id);
        bestArea += p.area;
      }
    }
    const bestId = -1;
    for (var i = 0; i < label.length; i++) {
      if (ids.contains(label[i])) label[i] = bestId;
    }
    if (bestArea < cw * ch * 0.06 || bestArea > cw * ch * 0.85) return null;

    // Bölgenin dört yandaki uç noktaları; kenara değen taraf güvenilmez.
    final left = <(double, double)>[], right = <(double, double)>[];
    final top = <(double, double)>[], bottom = <(double, double)>[];
    var touches = 0;
    var x0 = cw, x1 = 0, y0 = ch, y1 = 0;
    for (var y = 0; y < ch; y++) {
      int? a, b;
      for (var x = 0; x < cw; x++) {
        if (label[y * cw + x] != bestId) continue;
        a ??= x;
        b = x;
      }
      if (a == null) continue;
      left.add(((y + 0.5) * c, a * c.toDouble()));
      right.add(((y + 0.5) * c, (b! + 1) * c.toDouble()));
      x0 = math.min(x0, a);
      x1 = math.max(x1, b);
      y0 = math.min(y0, y);
      y1 = math.max(y1, y);
    }
    for (var x = 0; x < cw; x++) {
      int? a, b;
      for (var y = 0; y < ch; y++) {
        if (label[y * cw + x] != bestId) continue;
        a ??= y;
        b = y;
      }
      if (a == null) continue;
      top.add(((x + 0.5) * c, a * c.toDouble()));
      bottom.add(((x + 0.5) * c, (b! + 1) * c.toDouble()));
    }
    if (x0 <= 2) touches++;
    if (y0 <= 2) touches++;
    if (x1 >= cw - 3) touches++;
    if (y1 >= ch - 3) touches++;
    // Masanın kendisi açık renkliyse beyaz bölge kadrajı doldurur.
    if (touches >= 2 || left.length < 10 || top.length < 10) return null;

    final px0 = x0 * c.toDouble(), px1 = (x1 + 1) * c.toDouble();
    final py0 = y0 * c.toDouble(), py1 = (y1 + 1) * c.toDouble();
    final tilt = _lineTilt(px0, px1, py0, py1);
    final upright = -tilt;
    final sides = _Sides(
      left: _support(left, -1, upright),
      right: _support(right, 1, upright),
      top: _support(top, -1, tilt),
      bottom: _support(bottom, 1, tilt),
    );
    final q = sides.corners;
    final bw = ((q[1] - q[0]).distance + (q[2] - q[3]).distance) / 2;
    final bh = ((q[3] - q[0]).distance + (q[2] - q[1]).distance) / 2;
    if (bw < 40 || bh < 40) return null;
    // Bölge gerçekten dörtgen mi: içinin çoğu beyaz olmalı.
    var inside = 0, filled = 0;
    for (var i = 1; i < 20; i++) {
      for (var j = 1; j < 20; j++) {
        final p = Offset.lerp(
          Offset.lerp(q[0], q[1], i / 20)!,
          Offset.lerp(q[3], q[2], i / 20)!,
          j / 20,
        )!;
        final x = (p.dx / c).floor(), y = (p.dy / c).floor();
        if (x < 0 || y < 0 || x >= cw || y >= ch) continue;
        inside++;
        if (white[y * cw + x] == 1) filled++;
      }
    }
    if (inside < 100 || filled < inside * 0.85) return null;
    // Belge beyazdır: kenarı boydan boya belirgin, içi çevresinden açık.
    if (!looksLikePaper(bright, w, h, q)) return null;

    List<Offset> norm(List<Offset> q) => [
      for (final o in q)
        Offset((o.dx / w).clamp(0.0, 1.0), (o.dy / h).clamp(0.0, 1.0)),
    ];
    List<Offset> inset(List<Offset> q, double k) {
      final m = (q[0] + q[1] + q[2] + q[3]) / 4;
      return [for (final o in q) m + (o - m) * (1 - k)];
    }

    BookPage page(_Sides s) {
      final p = s.corners;
      return BookPage(norm(inset(p, 0.08)), norm(p));
    }

    // Tek sayfa (dik duran) ikiye bölünmez.
    final fold = bw < bh * 0.85 ? null : _findFold(sides, bw, bh);
    final pages = fold == null
        ? [page(sides)]
        : [
            page(
              _Sides(
                left: sides.left,
                right: fold,
                top: sides.top,
                bottom: sides.bottom,
              ),
            ),
            page(
              _Sides(
                left: fold,
                right: sides.right,
                top: sides.top,
                bottom: sides.bottom,
              ),
            ),
          ];
    // Kitapta yazı olur: beyaz duvar, masa ya da boş şekil böyle elenir.
    final text = _textCells();
    if (!pages.any(
      (p) => _hasLines(p.text) && _textShare(text, p.page) > 0.08,
    )) {
      return null;
    }
    return pages;
  }

  /// Sayfanın ne kadarı yazı hücresi.
  double _textShare(Uint8List text, List<Offset> page) {
    final q = [for (final o in page) Offset(o.dx * w, o.dy * h)];
    var n = 0, hits = 0;
    for (var i = 1; i < 16; i++) {
      for (var j = 1; j < 16; j++) {
        final p = Offset.lerp(
          Offset.lerp(q[0], q[1], i / 16)!,
          Offset.lerp(q[3], q[2], i / 16)!,
          j / 16,
        )!;
        final x = (p.dx / _cell).floor(), y = (p.dy / _cell).floor();
        if (x < 0 || y < 0 || x >= cw || y >= ch) continue;
        n++;
        hits += text[y * cw + x];
      }
    }
    return n == 0 ? 0 : hits / n;
  }

  /// Ortadaki kıvrım: iki sayfanın birleştiği, gölgeli ve yazısız dik çizgi.
  _Line? _findFold(_Sides book, double bw, double bh) {
    final q = book.corners;
    final yTop = (q[0].dy + q[1].dy) / 2, yBottom = (q[2].dy + q[3].dy) / 2;
    final rows = <double>[
      for (var i = 0; i < 40; i++)
        yTop + (yBottom - yTop) * (0.08 + 0.84 * i / 39),
    ];
    final band = math.max(2.0, bw * 0.012);
    final near = bw * 0.05;
    double meanAlong(_Line line, double shift, Uint8List m) {
      var sum = 0.0;
      for (final y in rows) {
        sum += _at(m, line(y) + shift, y);
      }
      return sum / rows.length;
    }

    double inkAlong(_Line line) {
      var n = 0, hits = 0;
      for (final y in rows) {
        for (var k = -band; k <= band; k += 1) {
          final x = (line(y) + k).round(), yy = y.round();
          if (x < 0 || x >= w || yy < 0 || yy >= h) continue;
          n++;
          hits += ink[yy * w + x];
        }
      }
      return n == 0 ? 1 : hits / n;
    }

    // Sayfanın genel yazı yoğunluğu, kıvrımdaki boşlukla kıyaslamak için.
    var allInk = 0.0;
    for (var i = 1; i < 10; i++) {
      final x = Offset.lerp(q[0], q[1], i / 10)!;
      final xb = Offset.lerp(q[3], q[2], i / 10)!;
      allInk += inkAlong(
        _Line(
          x.dx - (xb.dx - x.dx) / (xb.dy - x.dy) * x.dy,
          (xb.dx - x.dx) / (xb.dy - x.dy),
        ),
      );
    }
    allInk = math.max(0.01, allInk / 9);

    var best = double.infinity;
    _Line? fold;
    final slope0 = (book.left.slope + book.right.slope) / 2;
    for (var s = -4; s <= 4; s++) {
      final slope = slope0 + s * 0.015;
      for (var f = 0.3; f <= 0.7; f += 0.004) {
        final top = Offset.lerp(q[0], q[1], f)!;
        final line = _Line(top.dx - slope * top.dy, slope);
        final here = meanAlong(line, 0, g);
        final around =
            (meanAlong(line, -near, g) + meanAlong(line, near, g)) / 2;
        final dark = here / math.max(1, around); // kıvrım gölgesi: < 1
        final gap = inkAlong(line) / allInk; // yazısız şerit: < 1
        final cost = dark + 0.35 * gap + (f - 0.5).abs() * 0.6;
        if (cost < best) {
          best = cost;
          fold = line;
        }
      }
    }
    return best < 1.12 ? fold : null;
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
    final text = _textCells();
    final block = _mainBlock(text);
    if (block == null) return const [];
    // Önce ortadaki kıvrım çizgisi (koyu, düz, boydan boya); yoksa iki
    // sayfa arasındaki yazısız şerit.
    final fold = _foldLine(block);
    _foldFound = fold != null;
    final span = _foldSpan;
    if (fold != null && span != null) {
      final (top, bottom) = span;
      final pad = (bottom - top) * 0.05;
      for (var i = 0; i < block.length; i++) {
        final y = (i ~/ cw + 0.5) * _cell;
        if (y < top - pad || y > bottom + pad) block[i] = 0;
      }
    }
    final split = fold ?? _findGutter(block);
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

  /// İki sayfanın birleştiği kıvrım: her satırda iki yanından belirgin koyu,
  /// düz bir çizgi. Gerçek kitaplarda en güvenilir ayrımdır.
  _Line? _foldLine(Uint8List block) {
    final (x0, x1, y0, y1) = _bounds(block);
    final bw = x1 - x0, bh = y1 - y0;
    if (bw < bh * 0.8) return null; // tek sayfa dik durur
    final mid = (y0 + y1) / 2;
    final rows = <int>[
      for (var y = (y0 + bh * 0.05).toInt(); y < y0 + bh * 0.95; y += 2) y,
    ];
    if (rows.length < 20) return null;
    final upright = -_lineTilt(x0, x1, y0, y1);
    var bestFrac = 0.0, bestDepth = 0.0;
    _Line? best;
    for (var s = -4; s <= 4; s++) {
      final slope = upright + s * 0.0125;
      for (var c = x0 + bw * 0.3; c < x0 + bw * 0.7; c++) {
        var hits = 0;
        final depths = <int>[];
        for (final y in rows) {
          final x = (c + slope * (y - mid)).round();
          if (x < 8 || x >= w - 8) continue;
          final row = y * w, v = g[row + x];
          final near = (g[row + x - 4] + g[row + x + 4]) ~/ 2 - v;
          final far = (g[row + x - 8] + g[row + x + 8]) ~/ 2 - v;
          if (near > 3 && far > 3) hits++;
          depths.add(far);
        }
        if (depths.isEmpty) continue;
        final frac = hits / rows.length;
        depths.sort();
        final depth = depths[depths.length ~/ 2].toDouble();
        if (frac > bestFrac + 0.02 ||
            (frac > bestFrac - 0.02 && depth > bestDepth)) {
          bestFrac = math.max(bestFrac, frac);
          bestDepth = depth;
          best = _Line(c - slope * mid, slope);
        }
      }
    }
    // Derin kıvrım satırların bir kısmında (resim, kenar dışı) görünmese de
    // yeter.
    final found =
        (bestFrac >= 0.75 && bestDepth >= 8) ||
        (bestFrac >= 0.55 && bestDepth >= 30);
    if (!found) return null;
    // Kıvrımın boyu kitabın boyudur: masanın kenarı gibi kitabın altındaki ya
    // da üstündeki çizgiler yazı bloğundan atılır.
    var runStart = -1, runEnd = -1, start = -1, last = -1;
    for (final y in rows) {
      final x = best!(y.toDouble()).round();
      if (x < 8 || x >= w - 8) continue;
      final row = y * w, v = g[row + x];
      final far = (g[row + x - 8] + g[row + x + 8]) ~/ 2 - v;
      if (far <= 3) continue;
      if (start < 0 || y - last > bh * 0.06) start = y;
      last = y;
      if (last - start > runEnd - runStart) {
        runStart = start;
        runEnd = last;
      }
    }
    _foldSpan = (runStart.toDouble(), runEnd.toDouble());
    return best;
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

    /// Kenarı kâğıdın kendi kenarına kadar dışarı iter. Kâğıt kenarı,
    /// kenar boyunca uzanan ince koyu çizgidir (gölge, sayfa destesi). Masa
    /// kâğıt kadar açık renkliyse kararmaya bakmak yetmez: kenar çizgisi
    /// yoksa yazının çevresinde dar bir pay bırakılır.
    _Line grow(
      _Line side,
      bool vertical,
      int sign,
      double t0,
      double t1,
      double limit,
    ) {
      double inkAt(double d) {
        var hits = 0;
        const n = 24;
        for (var i = 1; i <= n; i++) {
          final t = t0 + (t1 - t0) * i / (n + 1);
          final q = side(t) + sign * d;
          var any = false;
          for (var k = -1; k <= 1 && !any; k++) {
            final v = vertical ? _at(ink, q + k, t) : _at(ink, t, q + k);
            any = v == 1;
          }
          if (any) hits++;
        }
        return hits / n;
      }

      double? edge;
      var dark = false;
      for (var d = 2.0; d <= limit; d += 1) {
        // Kâğıttan belirgin biçimde koyu bölgeye geçildiyse dur.
        final v = <int>[];
        for (var i = 1; i < 12; i++) {
          final t = t0 + (t1 - t0) * i / 12;
          final q = side(t) + sign * d;
          v.add(vertical ? _at(g, q, t) : _at(g, t, q));
        }
        v.sort();
        if (v[v.length ~/ 2] < paper * 0.78) {
          dark = true;
          edge ??= d - 1;
          break;
        }
        if (inkAt(d) >= 0.5) edge = d;
      }
      final d = edge ?? (dark ? limit : limit * 0.25);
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
