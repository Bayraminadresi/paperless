import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:vector_math/vector_math_64.dart' show Matrix4;

import '../ocr/ocr_service.dart';

class PdfExporter {
  static const _fontAsset = 'assets/fonts/Roboto-Regular.ttf';

  /// Her sayfa görüntüsünden bir PDF sayfası üretir, [out] dosyasına yazar.
  /// [text] verilirse tanınan satırlar görüntünün üstüne görünmez yazı olarak
  /// konur; PDF başka uygulamalarda da aranır ve kopyalanır.
  static Future<void> create(
    List<String> pagePaths,
    File out, {
    List<OcrPageText>? text,
  }) async {
    final doc = pw.Document();
    final font = text != null && text.any((t) => t.lines.isNotEmpty)
        ? pw.Font.ttf(await rootBundle.load(_fontAsset))
        : null;
    for (var i = 0; i < pagePaths.length; i++) {
      final bytes = await File(pagePaths[i]).readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final w = frame.image.width;
      final h = frame.image.height;
      frame.image.dispose();
      codec.dispose();
      final format = PdfPageFormat(595, 595 * h / w, marginAll: 0);
      final lines = font != null && i < text!.length
          ? text[i].lines
          : const <OcrLine>[];
      doc.addPage(
        pw.Page(
          pageFormat: format,
          margin: pw.EdgeInsets.zero,
          build: (_) => pw.Stack(
            fit: pw.StackFit.expand,
            children: [
              pw.Image(pw.MemoryImage(bytes), fit: pw.BoxFit.fill),
              if (lines.isNotEmpty) _TextLayer(lines, font!),
            ],
          ),
        ),
      );
    }
    // Yarım kalan yazma eski PDF'i bozmasın: önce geçici dosya, sonra taşı.
    final tmp = File('${out.path}.tmp');
    await tmp.writeAsBytes(await doc.save(), flush: true);
    await tmp.rename(out.path);
  }
}

/// Tanınan satırları görüntüdeki yerlerine, açılarıyla, görünmez yazar.
class _TextLayer extends pw.StatelessWidget {
  _TextLayer(this.lines, this.font);

  final List<OcrLine> lines;
  final pw.Font font;

  @override
  pw.Widget build(pw.Context context) {
    final pdfFont = font.getFont(context);
    final format = context.page.pageFormat;
    return pw.CustomPaint(
      size: PdfPoint(format.width, format.height),
      painter: (canvas, size) {
        for (final line in lines) {
          _drawLine(canvas, size, pdfFont, line);
        }
      },
    );
  }

  static void _drawLine(
    PdfGraphics canvas,
    PdfPoint size,
    PdfFont font,
    OcrLine line,
  ) {
    final text = String.fromCharCodes(
      line.text.runes.where(font.isRuneSupported),
    ).trim();
    if (text.isEmpty) return;
    // PDF'te y yukarı doğrudur.
    PdfPoint at(ui.Offset o) => PdfPoint(o.dx * size.x, (1 - o.dy) * size.y);
    final topLeft = at(line.corners[0]);
    final bottomRight = at(line.corners[2]);
    final bottomLeft = at(line.corners[3]);
    final dx = bottomRight.x - bottomLeft.x;
    final dy = bottomRight.y - bottomLeft.y;
    final width = math.sqrt(dx * dx + dy * dy);
    final height = math.sqrt(
      math.pow(topLeft.x - bottomLeft.x, 2) +
          math.pow(topLeft.y - bottomLeft.y, 2),
    );
    if (width < 1 || height < 1) return;
    final fontSize = height * 0.85;
    final natural = font.stringMetrics(text).advanceWidth * fontSize;
    if (natural <= 0) return;
    canvas
      ..saveContext()
      ..setTransform(
        Matrix4.identity()
          ..translateByDouble(bottomLeft.x, bottomLeft.y, 0, 1)
          ..rotateZ(math.atan2(dy, dx)),
      )
      ..drawString(
        font,
        fontSize,
        text,
        0,
        height * 0.2,
        scale: width / natural,
        mode: PdfTextRenderingMode.invisible,
      )
      ..restoreContext();
  }
}
