import 'dart:io';
import 'dart:ui' as ui;

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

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
}

class OcrService {
  /// Her sayfanın metnini ve satır konumlarını döner. [onPage] sıradaki
  /// sayfanın numarasıyla (1'den başlar) çağrılır.
  Future<List<OcrPageText>> recognizePages(
    List<String> pagePaths, {
    void Function(int page)? onPage,
  }) async {
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final pages = <OcrPageText>[];
      for (final path in pagePaths) {
        onPage?.call(pages.length + 1);
        final size = await _imageSize(path);
        final result =
            await recognizer.processImage(InputImage.fromFilePath(path));
        pages.add(
          OcrPageText(
            text: result.text,
            lines: [
              for (final b in result.blocks)
                for (final l in b.lines)
                  if (l.text.trim().isNotEmpty)
                    OcrLine(text: l.text, corners: _corners(l, size)),
            ],
          ),
        );
      }
      return pages;
    } finally {
      await recognizer.close();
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
    final codec = await ui.instantiateImageCodec(await File(path).readAsBytes());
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
      final result =
          await recognizer.processImage(InputImage.fromFilePath(imagePath));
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
