import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:paperless/data/pdf_exporter.dart';
import 'package:paperless/ocr/ocr_service.dart';
import 'package:paperless/scan/session.dart';

Future<String> _whitePage(Directory dir, int w, int h) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawColor(const ui.Color(0xFFFFFFFF), ui.BlendMode.src);
  final image = await recorder.endRecording().toImage(w, h);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  final file = File('${dir.path}/page_$w.png');
  await file.writeAsBytes(data!.buffer.asUint8List());
  return file.path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('rotating a page four times returns edits to their place', () {
    var size = const ui.Size(1000, 1400);
    var strokes = [
      Stroke(color: 1, width: 0.01, points: [const ui.Offset(0.1, 0.2)]),
    ];
    var signatures = [
      SignaturePlacement(imagePath: 'a', cx: 0.8, cy: 0.9, width: 0.3),
    ];

    strokes = PageRotation.strokes(strokes, size);
    signatures = PageRotation.signatures(signatures, size);
    // Sol üstteki nokta sağ üste, sağ alttaki imza sol alta gider.
    expect(strokes.first.points.first.dx, closeTo(0.8, 1e-9));
    expect(strokes.first.points.first.dy, closeTo(0.1, 1e-9));
    expect(signatures.first.cx, closeTo(0.1, 1e-9));
    expect(signatures.first.cy, closeTo(0.8, 1e-9));
    expect(signatures.first.turns, 1);

    for (var i = 0; i < 3; i++) {
      size = size.flipped;
      strokes = PageRotation.strokes(strokes, size);
      signatures = PageRotation.signatures(signatures, size);
    }
    expect(strokes.first.points.first.dx, closeTo(0.1, 1e-9));
    expect(strokes.first.width, closeTo(0.01, 1e-9));
    expect(signatures.first.width, closeTo(0.3, 1e-9));
    expect(signatures.first.turns, 0);
  });

  testWidgets('PDF carries recognized text, upright and sideways', (t) async {
    await t.runAsync(() async {
      final dir = Directory('build/test_pdf')..createSync(recursive: true);
      final page = await _whitePage(dir, 1000, 1400);
      final out = File('${dir.path}/searchable.pdf');
      await PdfExporter.create([page, page], out, text: const [
        OcrPageText(text: '', lines: [
          OcrLine(text: 'Işık ğüşöç İĞÜŞÖÇ ölçüm raporu', corners: [
            ui.Offset(0.1, 0.1),
            ui.Offset(0.9, 0.1),
            ui.Offset(0.9, 0.13),
            ui.Offset(0.1, 0.13),
          ]),
        ]),
        OcrPageText(text: '', lines: [
          OcrLine(text: 'Yan duran satır', corners: [
            ui.Offset(0.5, 0.2),
            ui.Offset(0.5, 0.6),
            ui.Offset(0.46, 0.6),
            ui.Offset(0.46, 0.2),
          ]),
        ]),
      ]);
      expect(out.lengthSync(), greaterThan(1000));
      expect(File('${out.path}.tmp').existsSync(), isFalse);

      final plain = File('${dir.path}/plain.pdf');
      await PdfExporter.create([page], plain);
      expect(plain.lengthSync(), greaterThan(500));
    });
  });
}
