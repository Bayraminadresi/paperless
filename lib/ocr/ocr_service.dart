import 'dart:convert';
import 'dart:io';
import 'dart:math' show Point;
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:path/path.dart' as p;

/// Tanınan metin bloğu; [rect] görüntü boyutuna normalize (0–1).
class OcrBlock {
  final String text;
  final ui.Rect rect;

  const OcrBlock({required this.text, required this.rect});
}

class OcrPageResult {
  final List<OcrBlock> blocks;
  final ui.Size imageSize;

  const OcrPageResult({required this.blocks, required this.imageSize});
}

/// Tanınan satır; [corners] görüntü boyutuna normalize, yazıya göre sol-üst,
/// sağ-üst, sağ-alt, sol-alt (yan duran yazıda da).
class OcrLine {
  final String text;
  final List<ui.Offset> corners;

  /// Harflerin satırdaki yeri: [text] içindeki sırası ve satırın üst kenarı
  /// boyunca başladığı/bittiği oran (0 = sol köşe, 1 = sağ köşe). Eski
  /// kayıtlarda boştur.
  final List<OcrGlyph> glyphs;

  const OcrLine({
    required this.text,
    required this.corners,
    this.glyphs = const [],
  });

  /// [start]–[end] (asıl metinde, [end] dahil) aralığının satır üstündeki
  /// payı. Harf konumu yoksa harfler eşit genişlikte sayılır.
  (double, double) span(int start, int end) {
    if (glyphs.isNotEmpty) {
      OcrGlyph? first, last;
      for (final g in glyphs) {
        if (g.at < start || g.at > end) continue;
        first ??= g;
        last = g;
      }
      if (first != null) return (first.from, last!.to);
    }
    final n = text.length;
    if (n == 0) return (0, 1);
    return (start / n, ((end + 1) / n).clamp(0.0, 1.0));
  }
}

class OcrGlyph {
  final int at;
  final double from, to;

  const OcrGlyph(this.at, this.from, this.to);
}

/// ML Kit kelime/harf kutularından [OcrGlyph] listesi. [words] satırdaki
/// kelimeler sırasıyla: her biri (kelime, [(harf, köşeler)]). Köşeler ve
/// [lineCorners] aynı koordinat sisteminde (piksel ya da oran) olmalı.
List<OcrGlyph> buildGlyphs(
  String text,
  List<ui.Offset> lineCorners,
  List<(String, List<(String, List<ui.Offset>)>)> words,
) {
  if (lineCorners.length != 4) return const [];
  final p0 = lineCorners[0], dir = lineCorners[1] - lineCorners[0];
  final len2 = dir.dx * dir.dx + dir.dy * dir.dy;
  if (len2 == 0) return const [];
  double t(ui.Offset o) =>
      (((o - p0).dx * dir.dx + (o - p0).dy * dir.dy) / len2).clamp(0.0, 1.0);
  final out = <OcrGlyph>[];
  var cursor = 0;
  for (final (word, symbols) in words) {
    final w = text.indexOf(word, cursor);
    if (w < 0) continue;
    var at = w;
    for (final (sym, corners) in symbols) {
      final i = sym.isEmpty ? -1 : text.indexOf(sym, at);
      if (i < 0 || i >= w + word.length || corners.isEmpty) continue;
      final ts = [for (final c in corners) t(c)];
      out.add(
        OcrGlyph(
          i,
          ts.reduce((a, b) => a < b ? a : b),
          ts.reduce((a, b) => a > b ? a : b),
        ),
      );
      at = i + sym.length;
    }
    cursor = w + word.length;
  }
  return out;
}

class OcrPageText {
  final String text;
  final List<OcrLine> lines;

  const OcrPageText({required this.text, required this.lines});

  Map<String, Object?> toJson() => {
    'text': text,
    'lines': [
      for (final l in lines)
        {
          'text': l.text,
          'c': [
            for (final o in l.corners) ...[o.dx, o.dy],
          ],
          if (l.glyphs.isNotEmpty)
            'g': [
              for (final g in l.glyphs) ...[g.at, g.from, g.to],
            ],
        },
    ],
  };

  factory OcrPageText.fromJson(Map<String, Object?> m) => OcrPageText(
    text: m['text'] as String,
    lines: [
      for (final l in (m['lines'] as List).cast<Map<String, Object?>>())
        OcrLine(
          text: l['text'] as String,
          corners: [
            for (var i = 0; i + 1 < (l['c'] as List).length; i += 2)
              ui.Offset(
                ((l['c'] as List)[i] as num).toDouble(),
                ((l['c'] as List)[i + 1] as num).toDouble(),
              ),
          ],
          glyphs: [
            if (l['g'] case final List g)
              for (var i = 0; i + 2 < g.length; i += 3)
                OcrGlyph(
                  (g[i] as num).toInt(),
                  (g[i + 1] as num).toDouble(),
                  (g[i + 2] as num).toDouble(),
                ),
          ],
        ),
    ],
  );
}

/// Sayfa görüntüsünün içeriğine göre tutulan OCR sonuçları:
/// `<görüntünün klasörü>/ocr/<md5>.json`. Bir sayfa döndürülmeden ya da
/// düzenlenmeden metni yeniden tanınmaz (sayfa silmek, sıralamak, imza
/// eklemek yalnız değişen sayfayı tanıtır).
class OcrCache {
  OcrCache._();

  static const _version = 'v2'; // v2: harf konumları

  static Directory dirFor(String imagePath) =>
      Directory(p.join(p.dirname(imagePath), 'ocr'));

  static Future<String> keyOf(String imagePath) async =>
      '$_version-${md5.convert(await File(imagePath).readAsBytes())}';

  static Future<OcrPageText?> read(String imagePath, String key) async {
    try {
      final f = File(p.join(dirFor(imagePath).path, '$key.json'));
      if (!await f.exists()) return null;
      return OcrPageText.fromJson(
        jsonDecode(await f.readAsString()) as Map<String, Object?>,
      );
    } catch (_) {
      return null; // bozuk kayıt: yeniden tanınır
    }
  }

  static Future<void> write(
    String imagePath,
    String key,
    OcrPageText page,
  ) async {
    try {
      final dir = dirFor(imagePath);
      await dir.create(recursive: true);
      await File(p.join(dir.path, '$key.json'))
          .writeAsString(jsonEncode(page.toJson()), flush: true);
    } catch (_) {
      // önbellek yazılamazsa yalnız bir dahakine yeniden tanınır
    }
  }

  /// [dir] içinde [keep] dışındaki kayıtları siler (artık olmayan sayfalar).
  static Future<void> prune(Directory dir, Set<String> keep) async {
    if (!await dir.exists()) return;
    await for (final e in dir.list()) {
      if (e is File && !keep.contains(p.basenameWithoutExtension(e.path))) {
        await e.delete().catchError((_) => e);
      }
    }
  }
}

class OcrService {
  /// Her sayfanın metnini ve satır konumlarını döner. [onPage] sıradaki
  /// sayfanın numarasıyla (1'den başlar) çağrılır.
  Future<List<OcrPageText>> recognizePages(
    List<String> pagePaths, {
    void Function(int page)? onPage,
  }) async {
    TextRecognizer? recognizer;
    try {
      final pages = <OcrPageText>[];
      for (final path in pagePaths) {
        onPage?.call(pages.length + 1);
        final key = await OcrCache.keyOf(path);
        final cached = await OcrCache.read(path, key);
        if (cached != null) {
          pages.add(cached);
          continue;
        }
        recognizer ??= TextRecognizer(script: TextRecognitionScript.latin);
        final size = await _imageSize(path);
        final result = await recognizer.processImage(
          InputImage.fromFilePath(path),
        );
        final page = OcrPageText(
          text: result.text,
          lines: [
            for (final b in result.blocks)
              for (final l in b.lines)
                if (l.text.trim().isNotEmpty) _line(l, size),
          ],
        );
        await OcrCache.write(path, key, page);
        pages.add(page);
      }
      return pages;
    } finally {
      await recognizer?.close();
    }
  }

  static OcrLine _line(TextLine l, ui.Size size) {
    final corners = _corners(l, size);
    // Oranlar piksel düzleminde hesaplanır (en/boy farkı izdüşümü bozmasın).
    ui.Offset px(Point<int> c) => ui.Offset(c.x.toDouble(), c.y.toDouble());
    return OcrLine(
      text: l.text,
      corners: corners,
      glyphs: buildGlyphs(
        l.text,
        [
          for (final o in corners)
            ui.Offset(o.dx * size.width, o.dy * size.height),
        ],
        [
          for (final e in l.elements)
            (
              e.text,
              [
                for (final s in e.symbols)
                  (s.text, [for (final c in s.cornerPoints) px(c)]),
              ],
            ),
        ],
      ),
    );
  }

  static List<ui.Offset> _corners(TextLine line, ui.Size size) {
    final r = line.boundingBox;
    final points = line.cornerPoints.length == 4
        ? [
            for (final c in line.cornerPoints)
              ui.Offset(c.x.toDouble(), c.y.toDouble()),
          ]
        : [r.topLeft, r.topRight, r.bottomRight, r.bottomLeft];
    return [
      for (final o in points) ui.Offset(o.dx / size.width, o.dy / size.height),
    ];
  }

  static Future<ui.Size> _imageSize(String path) async {
    final codec = await ui.instantiateImageCodec(
      await File(path).readAsBytes(),
    );
    final frame = await codec.getNextFrame();
    final size = ui.Size(
      frame.image.width.toDouble(),
      frame.image.height.toDouble(),
    );
    frame.image.dispose();
    codec.dispose();
    return size;
  }

  /// Tek görüntüdeki metin bloklarını normalize dikdörtgenleriyle döner.
  /// Sonuç DB'ye yazılmaz.
  Future<OcrPageResult> recognizeBlocks(String imagePath) async {
    final size = await _imageSize(imagePath);
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final result = await recognizer.processImage(
        InputImage.fromFilePath(imagePath),
      );
      final blocks = <OcrBlock>[];
      for (final b in result.blocks) {
        final text = b.text.trim();
        if (text.isEmpty) continue;
        final r = b.boundingBox;
        blocks.add(
          OcrBlock(
            text: text,
            rect: ui.Rect.fromLTRB(
              (r.left / size.width).clamp(0.0, 1.0),
              (r.top / size.height).clamp(0.0, 1.0),
              (r.right / size.width).clamp(0.0, 1.0),
              (r.bottom / size.height).clamp(0.0, 1.0),
            ),
          ),
        );
      }
      return OcrPageResult(blocks: blocks, imageSize: size);
    } finally {
      await recognizer.close();
    }
  }
}
