import 'dart:io';
import 'dart:ui' as ui;

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

class PdfExporter {
  /// Her sayfa görüntüsünden bir PDF sayfası üretir, [out] dosyasına yazar.
  static Future<void> create(List<String> pagePaths, File out) async {
    final doc = pw.Document();
    for (final path in pagePaths) {
      final bytes = await File(path).readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final w = frame.image.width;
      final h = frame.image.height;
      frame.image.dispose();
      codec.dispose();
      final format = PdfPageFormat(595, 595 * h / w, marginAll: 0);
      doc.addPage(
        pw.Page(
          pageFormat: format,
          margin: pw.EdgeInsets.zero,
          build: (_) => pw.Image(pw.MemoryImage(bytes), fit: pw.BoxFit.fill),
        ),
      );
    }
    await out.writeAsBytes(await doc.save());
  }
}
