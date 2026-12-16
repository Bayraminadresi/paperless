import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperless/scan/continuous_scanner.dart';
import 'package:paperless/scan/cv_service.dart';
import 'package:paperless/scan/page_signature.dart';
import 'package:paperless/scan/sharpness.dart';

const _pw = 620, _ph = 877; // kâğıt
const _fw = 960, _fh = 720; // kamera karesi (sensör yatay)

void _fill(Uint8List page, int x, int y, int w, int h, int value) {
  for (var r = y; r < y + h; r++) {
    page.fillRange(r * _pw + x, r * _pw + x + w, value);
  }
}

/// Satır satır "kelime" lekelerinden oluşan sayfa.
Uint8List _textPage(int seed) {
  final rnd = math.Random(seed);
  final page = Uint8List(_pw * _ph)..fillRange(0, _pw * _ph, 240);
  for (var y = 60; y < _ph - 60; y += 18) {
    if (rnd.nextInt(8) == 0) continue;
    var x = 60;
    final end = rnd.nextInt(5) == 0 ? 200 + rnd.nextInt(300) : _pw - 60;
    while (true) {
      final w = 12 + rnd.nextInt(45);
      if (x + w > end) break;
      _fill(page, x, y, w, 8, 60);
      x += w + 7;
    }
  }
  return page;
}

/// Aynı basılı form; yalnız kutuların içi [seed]'e göre değişir.
Uint8List _formPage(int seed) {
  final page = Uint8List(_pw * _ph)..fillRange(0, _pw * _ph, 240);
  final printed = math.Random(1), filled = math.Random(seed);
  for (var y = 70; y < _ph - 80; y += 46) {
    _fill(page, 60, y + 8, 50 + printed.nextInt(90), 12, 40);
    for (final top in [y, y + 34]) {
      _fill(page, 230, top, 330, 2, 60);
    }
    for (final left in [230, 558]) {
      _fill(page, left, y, 2, 36, 60);
    }
    for (var x = 240; x < 420 + filled.nextInt(80);) {
      final w = 10 + filled.nextInt(40);
      _fill(page, x, y + 10, w, 14, 70);
      x += w + 6 + filled.nextInt(10);
    }
  }
  return page;
}

/// [page]'i yan yatmış ve [angle] kadar dönmüş olarak çeker.
PageSignature _shoot(
  Uint8List page, {
  double angle = 0,
  double shade = 0,
  bool hand = false,
  int noise = 1,
}) {
  const w = 760.0, h = w * _pw / _ph;
  final cosA = math.cos(angle), sinA = math.sin(angle);
  Offset corner(double x, double y) => Offset(
        (_fw / 2 + x * cosA - y * sinA) / (_fw - 1),
        (_fh / 2 + x * sinA + y * cosA) / (_fh - 1),
      );
  final rnd = math.Random(noise);
  final frame = Uint8List(_fw * _fh);
  for (var fy = 0; fy < _fh; fy++) {
    for (var fx = 0; fx < _fw; fx++) {
      final dx = fx - _fw / 2, dy = fy - _fh / 2;
      final u = (dx * cosA + dy * sinA) / w + 0.5;
      final v = (-dx * sinA + dy * cosA) / h + 0.5;
      var value = 90.0;
      if (u >= 0 && u < 1 && v >= 0 && v < 1) {
        value = page[((1 - u) * (_ph - 1)).toInt() * _pw +
                (v * (_pw - 1)).toInt()]
            .toDouble();
      }
      if (hand && u > 0.72 && v > 0.7) value = 130;
      value *= 0.85 + shade * (fx / _fw - 0.5);
      frame[fy * _fw + fx] =
          (value + rnd.nextInt(13) - 6).round().clamp(0, 255);
    }
  }
  return PageSignature.fromLuma(frame, _fw, _fh, _fw, [
    corner(-w / 2 + 2, -h / 2 - 2),
    corner(w / 2 + 1, -h / 2 + 2),
    corner(w / 2 - 2, h / 2 + 1),
    corner(-w / 2 - 1, h / 2 - 2),
  ]);
}

const _quad = [
  Offset(0.1, 0.1),
  Offset(0.9, 0.1),
  Offset(0.9, 0.9),
  Offset(0.1, 0.9),
];

void main() {
  group('PageSignature', () {
    final page = _shoot(_textPage(1));

    test('recognizes the same page at another angle, light and noise', () {
      final again = _shoot(_textPage(1), angle: 0.08, shade: 0.4, noise: 2);
      expect(page.compare(again).isSame, isTrue);
    });

    test('still recognizes a page partly covered by a hand', () {
      final covered = _shoot(_textPage(1), angle: -0.03, hand: true, noise: 3);
      expect(page.compare(covered).looksSame, isTrue);
    });

    test('tells pages with the same layout apart', () {
      for (var seed = 2; seed < 10; seed++) {
        expect(page.compare(_shoot(_textPage(seed))).looksSame, isFalse);
      }
    });

    test('tells differently filled copies of one form apart', () {
      final form = _shoot(_formPage(5));
      final same = _shoot(_formPage(5), angle: 0.04, noise: 2);
      expect(form.compare(same).isSame, isTrue);
      for (var seed = 6; seed < 12; seed++) {
        expect(form.compare(_shoot(_formPage(seed))).isSame, isFalse);
      }
    });
  });

  group('ContinuousScanner', () {
    final one = _shoot(_textPage(1));
    final oneAgain = _shoot(_textPage(1), angle: 0.03, noise: 4);
    final two = _shoot(_textPage(2));
    late ContinuousScanner scanner;
    late int now;

    /// [ms] boyunca 10 kare/sn gösterir, ilk çekim isteğinde durur.
    ScanHint show(PageSignature? page, int ms) {
      var hint = ScanHint.searching;
      for (final end = now + ms; now < end;) {
        now += 100;
        hint = scanner.onFrame(now, page == null ? null : _quad, page);
        if (hint == ScanHint.capture) break;
      }
      return hint;
    }

    setUp(() {
      scanner = ContinuousScanner();
      now = 0;
    });

    test('captures each page once, only after it is still', () {
      expect(show(one, 500), ScanHint.holdStill);
      expect(show(one, 1000), ScanHint.capture);
      scanner.captured('a', one);
      expect(show(oneAgain, 10000), ScanHint.turnPage);
      show(null, 500);
      expect(show(oneAgain, 5000), ScanHint.turnPage);
      expect(show(two, 5000), ScanHint.capture);
      scanner.captured('b', two);
      expect(show(two, 5000), ScanHint.turnPage);
    });

    test('names an earlier page and takes it again once deleted', () {
      scanner
        ..captured('a', one)
        ..captured('b', two);
      expect(show(oneAgain, 5000), ScanHint.alreadyScanned);
      expect(scanner.matchedId, 'a');
      scanner
        ..keepOnly(['b'])
        ..resetStillness();
      expect(show(oneAgain, 5000), ScanHint.capture);
    });

    test('does nothing while paused', () {
      scanner.paused = true;
      expect(show(one, 5000), ScanHint.paused);
    });

    test('retries a bad shot twice, then accepts it', () {
      expect(scanner.reject(one), isTrue);
      expect(show(one, 100), ScanHint.holdStill);
      expect(scanner.retrying, isTrue);
      expect(scanner.reject(oneAgain), isTrue);
      expect(scanner.reject(one), isFalse);
      expect(scanner.reject(two), isTrue);
    });
  });

  test('sharpness drops when the page is blurred or shaken', () async {
    final page = _textPage(1);
    Uint8List smear(int rx, int ry) {
      final out = Uint8List.fromList(page);
      for (var y = ry; y < _ph - ry; y++) {
        for (var x = rx; x < _pw - rx; x++) {
          var sum = 0, n = 0;
          for (var dy = -ry; dy <= ry; dy++) {
            for (var dx = -rx; dx <= rx; dx++, n++) {
              sum += page[(y + dy) * _pw + x + dx];
            }
          }
          out[y * _pw + x] = sum ~/ n;
        }
      }
      return out;
    }

    expect(sharpness(page, _pw, _ph), greaterThan(0.5));
    expect(
      await sharpnessInBackground(page, _pw, _ph),
      sharpness(page, _pw, _ph),
    );
    expect(sharpness(smear(3, 3), _pw, _ph), lessThan(minSharpness));
    expect(sharpness(smear(4, 0), _pw, _ph), lessThan(minSharpness));
    final blank = Uint8List(_pw * _ph)..fillRange(0, _pw * _ph, 240);
    expect(sharpness(blank, _pw, _ph), 1);
  });

  test('live corners land on the same spot in a wider photo', () {
    final mapped = CvService.liveToPhoto(_quad, 9 / 16, 3 / 4);
    expect(mapped.first.dx, closeTo(0.2, 1e-9));
    expect(mapped.first.dy, closeTo(0.1, 1e-9));
    expect(
      CvService.liveToPhoto(_quad, 3 / 4, 3 / 4).first.dx,
      closeTo(0.1, 1e-9),
    );
  });
}
