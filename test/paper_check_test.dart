import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperless/scan/book_scanner.dart';
import 'package:paperless/scan/paper_check.dart';

const _w = 360, _h = 480;

Uint8List _scene({bool paper = true, bool noise = false}) {
  final rnd = math.Random(4);
  final g = Uint8List(_w * _h);
  for (var i = 0; i < g.length; i++) {
    g[i] = noise ? 40 + rnd.nextInt(180) : 80 + rnd.nextInt(8);
  }
  if (paper) {
    for (var y = 60; y < 420; y++) {
      for (var x = 50; x < 310; x++) {
        g[y * _w + x] = (y % 14 < 3 && x > 70 && x < 290) ? 90 : 215;
      }
    }
  }
  return g;
}

const _quad = [
  Offset(50, 60),
  Offset(309, 60),
  Offset(309, 419),
  Offset(50, 419),
];

void main() {
  test('kâğıt kabul edilir', () {
    expect(looksLikePaper(_scene(), _w, _h, _quad), isTrue);
  });

  test('kâğıt olmayan dörtgen reddedilir', () {
    // Düz masa: kenar yok.
    expect(looksLikePaper(_scene(paper: false), _w, _h, _quad), isFalse);
    // Dağınık doku: kenarlar boydan boya belirgin değil, içi tek renk değil.
    expect(
      looksLikePaper(_scene(paper: false, noise: true), _w, _h, _quad),
      isFalse,
    );
    // Kâğıdın yalnız bir köşesini kesen dörtgen.
    expect(
      looksLikePaper(_scene(), _w, _h, const [
        Offset(150, 200),
        Offset(355, 200),
        Offset(355, 475),
        Offset(150, 475),
      ]),
      isFalse,
    );
  });

  test('açık renkli masada masadan koyu kâğıt da kabul edilir', () {
    final g = Uint8List(_w * _h);
    for (var i = 0; i < g.length; i++) {
      g[i] = 236;
    }
    for (var y = 60; y < 420; y++) {
      for (var x = 50; x < 310; x++) {
        g[y * _w + x] = (y % 14 < 3 && x > 70 && x < 290) ? 90 : 212;
      }
    }
    expect(looksLikePaper(g, _w, _h, _quad), isFalse); // kitap yolu: eski kural
    expect(looksLikePaper(g, _w, _h, _quad, darkerInside: true), isTrue);
    // Açık masada gri nesne (dizüstü, kutu) kâğıt sayılmaz.
    for (var y = 60; y < 420; y++) {
      for (var x = 50; x < 310; x++) {
        g[y * _w + x] = 130;
      }
    }
    expect(looksLikePaper(g, _w, _h, _quad, darkerInside: true), isFalse);
  });

  test('yazı gibi sık doku kitap sayfası sayılmaz', () {
    final rnd = math.Random(9);
    final g = Uint8List(960 * 1280);
    for (var i = 0; i < g.length; i++) {
      g[i] = 60 + rnd.nextInt(170);
    }
    final view = BookView.of((bytes: g, width: 960, height: 1280));
    expect(view.pages, isEmpty);
  });
}
