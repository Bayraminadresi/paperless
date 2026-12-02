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

class OcrService {
  Future<String> recognize(List<String> pagePaths) async {
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final texts = <String>[];
      for (final path in pagePaths) {
        final result =
            await recognizer.processImage(InputImage.fromFilePath(path));
        texts.add(result.text);
      }
      return texts.join('\n\n');
    } finally {
      await recognizer.close();
    }
  }

  /// Tek görüntüdeki metin bloklarını normalize dikdörtgenleriyle döner.
  /// Sonuç DB'ye yazılmaz.
  Future<OcrPageResult> recognizeBlocks(String imagePath) async {
    final codec =
        await ui.instantiateImageCodec(await File(imagePath).readAsBytes());
    final frame = await codec.getNextFrame();
    final size = ui.Size(
      frame.image.width.toDouble(),
      frame.image.height.toDouble(),
    );
    frame.image.dispose();
    codec.dispose();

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
