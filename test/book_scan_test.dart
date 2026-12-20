import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperless/scan/book_detector.dart';
import 'package:paperless/scan/book_scanner.dart';
import 'package:paperless/scan/continuous_scanner.dart' show ScanHint;

const _w = 960, _h = 1280;

// Kitabın karedeki yeri: iki sayfa (850 × 600), kıvrım x = 480.
const _left = 55, _right = 905, _top = 340, _bottom = 940, _gutter = 480;

/// Açık kitap: üstte koyu ekran ve açık renkli yazı, altta koyu masa.
/// [pages] = 1 ise yalnız sol sayfa vardır.
GrayImage _book(
  int seed, {
  int dx = 0,
  int dy = 0,
  int pages = 2,
  int desk = 105,
  bool fold = false,
}) {
  final g = Uint8List(_w * _h)..fillRange(0, _w * _h, desk);
  void fill(int x, int y, int w, int h, int v) {
    for (var r = math.max(0, y); r < math.min(_h, y + h); r++) {
      g.fillRange(r * _w + (x).clamp(0, _w), r * _w + (x + w).clamp(0, _w), v);
    }
  }

  final screen = math.Random(99);
  fill(300, 0, _w - 300, 330, 35);
  for (var y = 15; y < 310; y += 16) {
    for (var x = 320; x < _w - 60;) {
      final w = 10 + screen.nextInt(40);
      fill(x, y, w, 7, 190);
      x += w + 8;
    }
  }

  final rnd = math.Random(seed);
  for (var page = 0; page < pages; page++) {
    final x0 = (page == 0 ? _left : _gutter) + dx;
    final x1 = (page == 0 ? _gutter : _right) + dx;
    fill(x0, _top + dy, x1 - x0, _bottom - _top, 225);
    for (var y = _top + 50; y < _bottom - 60; y += 15) {
      final end = rnd.nextInt(6) == 0 ? x0 + 120 + rnd.nextInt(150) : x1 - 38;
      var x = x0 + (rnd.nextInt(6) == 0 ? 65 : 38);
      while (true) {
        final w = 8 + rnd.nextInt(34);
        if (x + w > end) break;
        fill(x, y + dy, w, 7, 70);
        x += w + 6;
      }
    }
  }
  if (fold && pages == 2) {
    // Kıvrım: iki sayfanın birleştiği koyu düz çizgi; yanında bir resim.
    fill(_gutter + dx - 2, _top + dy, 4, _bottom - _top, 60);
    fill(_gutter + dx - 150, _top + dy + 120, 130, 200, 90);
  }
  return (bytes: g, width: _w, height: _h);
}

/// Kitap, sensörün yan yatmış karesinde ve [scanner]'ın gözünden.
BookFrame _frame(BookScanner scanner, GrayImage image) {
  final sensor = uprightGray(
    image.bytes,
    image.width,
    image.height,
    image.width,
    3,
    _h,
  );
  return analyzeBookFrame(
    sensor.bytes,
    sensor.width,
    sensor.height,
    sensor.width,
    1,
    scanner.last,
    scanner.previous,
    scanner.previousPages,
  );
}

void main() {
  test('açık kitapta sol ve sağ sayfa ayrı ayrı bulunur', () {
    for (var seed = 1; seed <= 4; seed++) {
      final view = BookView.of(_book(seed));
      expect(view.pages, hasLength(2));
      const truth = [
        [_left, _gutter],
        [_gutter, _right],
      ];
      for (var i = 0; i < 2; i++) {
        final q = view.pages[i].page;
        final corners = [
          Offset(truth[i][0] / _w, _top / _h),
          Offset(truth[i][1] / _w, _top / _h),
          Offset(truth[i][1] / _w, _bottom / _h),
          Offset(truth[i][0] / _w, _bottom / _h),
        ];
        for (var k = 0; k < 4; k++) {
          expect((q[k] - corners[k]).distance, lessThan(0.05));
        }
      }
    }
  });

  test('açık renkli masada kıvrım çizgisi sayfaları ayırır', () {
    for (var seed = 1; seed <= 3; seed++) {
      final view = BookView.of(_book(seed, desk: 228, fold: true));
      expect(view.pages, hasLength(2));
      final split = (view.pages[0].page[1].dx + view.pages[1].page[0].dx) / 2;
      expect((split - _gutter / _w).abs(), lessThan(0.015));
    }
  });

  test('tek sayfa ikiye bölünmez, yazısız görüntüde sayfa bulunmaz', () {
    expect(BookView.of(_book(5, pages: 1)).pages, hasLength(1));
    expect(BookView.of(_book(5, pages: 0)).pages, isEmpty);
  });

  test('sol-sağ çekilir, sayfa çevrilene kadar yeniden çekilmez', () {
    final scanner = BookScanner();
    final shots = <int>[];
    var now = 0;
    ScanHint show(int seed, int frames) {
      var hint = ScanHint.searching;
      for (var i = 0; i < frames; i++, now += 250) {
        // Elde tutulan telefon: kitap kare içinde gezinir.
        final image = _book(seed, dx: (i * 7) % 23 - 11, dy: (i * 5) % 17 - 8);
        hint = scanner.onFrame(now, _frame(scanner, image));
        if (hint == ScanHint.capture) {
          final photo = analyzeBookPhoto(
            _book(seed, dx: 6, dy: -4),
            scanner.previous,
            scanner.known,
          );
          expect(photo.matchesLive, isTrue);
          expect(photo.pages, hasLength(2));
          if (photo.repeatOf >= 0) {
            scanner.skip(photo.signatures);
            continue;
          }
          shots.add(seed);
          scanner.captured(
            ['$seed-sol', '$seed-sag'],
            photo.signatures,
            scanner.previous,
          );
        }
      }
      return hint;
    }

    expect(show(1, 9), ScanHint.turnPage);
    expect(show(2, 9), ScanHint.turnPage);
    expect(show(3, 9), ScanHint.turnPage);
    expect(show(1, 9), ScanHint.turnPage); // geri dönüldü
    expect(shots, [1, 2, 3]);

    // Silinen sayfalar yeniden taranabilir.
    scanner.keepOnly(['2-sol', '2-sag', '3-sol', '3-sag']);
    show(1, 9);
    expect(shots, [1, 2, 3, 1]);
  });

  test('kare ve fotoğraf arka planda çözümlenir', () async {
    final image = _book(1);
    final frame = await bookFrameInBackground(
      image.bytes,
      _w,
      _h,
      _w,
      0,
      const [],
      const [],
      const [], //
    );
    expect(frame.pages, hasLength(2));
    final photo = await bookPhotoInBackground(image, frame.signatures, [
      frame.signatures,
    ]);
    expect(photo.matchesLive, isTrue);
    expect(photo.repeatOf, 0);
  });

  test('duraklatınca çekmez', () {
    final scanner = BookScanner()..paused = true;
    for (var t = 0; t < 2000; t += 250) {
      expect(scanner.onFrame(t, _frame(scanner, _book(1))), ScanHint.paused);
    }
  });

  test('kötü çekim iki kez yeniden denenir', () {
    final scanner = BookScanner();
    expect([for (var i = 0; i < 3; i++) scanner.reject()], [true, true, false]);
  });

  test('koyu masada yazısız beyaz kâğıt kitap sayılmaz', () {
    final r = math.Random(1);
    final g = Uint8List(960 * 1280);
    for (var y = 0; y < 1280; y++) {
      for (var x = 0; x < 960; x++) {
        final paper = x > 150 && x < 810 && y > 400 && y < 880;
        g[y * 960 + x] = (paper ? 220 : 70) + r.nextInt(9);
      }
    }
    expect(detectBook(g, 960, 1280), isEmpty);
  });
}
