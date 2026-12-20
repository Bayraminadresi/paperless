import 'dart:convert';
import 'dart:io';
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

  const OcrLine({required this.text, required this.corners});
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

  static const _version = 'v1';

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
                if (l.text.trim().isNotEmpty)
                  OcrLine(text: l.text, corners: _corners(l, size)),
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
