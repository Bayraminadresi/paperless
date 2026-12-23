import 'package:flutter_test/flutter_test.dart';
import 'package:paperless/data/search_hits.dart';
import 'package:paperless/ocr/ocr_service.dart';

/// Yatay satır: x piksel aralıklarıyla harf kutusu.
List<Offset> box(double x0, double x1) => [
  Offset(x0, 0),
  Offset(x1, 0),
  Offset(x1, 10),
  Offset(x0, 10),
];

void main() {
  const corners = [
    Offset(0, 0),
    Offset(200, 0),
    Offset(200, 10),
    Offset(0, 10),
  ];

  test('vurgu harf kutularından hesaplanır (dar ve geniş harfler)', () {
    // "iii WWW": dar harfler 0–30, geniş harfler 60–200.
    final glyphs = buildGlyphs('iii WWW', corners, [
      ('iii', [('i', box(0, 10)), ('i', box(10, 20)), ('i', box(20, 30))]),
      (
        'WWW',
        [('W', box(60, 106)), ('W', box(106, 153)), ('W', box(153, 200))],
      ),
    ]);
    final line = OcrLine(text: 'iii WWW', corners: corners, glyphs: glyphs);
    final (folded, map) = foldWithMap(line.text);
    final at = folded.indexOf('www');
    final (a, b) = line.span(map[at], map[at + 2]);
    expect(a, closeTo(0.30, 0.001));
    expect(b, closeTo(1.0, 0.001));
    // Eşit genişlik varsayımı burada 4/7 ≈ 0.57'den başlatırdı.
    expect(line.span(0, 0).$2, closeTo(0.05, 0.001));
  });

  test('harf konumu olmayan eski kayıtta eşit genişlik kullanılır', () {
    const line = OcrLine(text: 'abcd', corners: corners);
    expect(line.span(1, 2), (0.25, 0.75));
  });

  test('harf konumları önbellek JSON’unda korunur', () {
    final page = OcrPageText(
      text: 'ab',
      lines: [
        OcrLine(
          text: 'ab',
          corners: corners,
          glyphs: const [OcrGlyph(0, 0, .4), OcrGlyph(1, .5, 1)],
        ),
      ],
    );
    final back = OcrPageText.fromJson(page.toJson());
    expect(back.lines.single.span(1, 1), (.5, 1.0));
  });
}
