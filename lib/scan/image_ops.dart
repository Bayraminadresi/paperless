import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:opencv_dart/opencv_dart.dart' as cv;

import 'session.dart' show SignaturePlacement, Stroke;

class ImageOps {
  ImageOps._();

  static Future<ui.Image> _decodeFile(String path) async {
    final codec = await ui.instantiateImageCodec(
      await File(path).readAsBytes(),
    );
    final frame = await codec.getNextFrame();
    codec.dispose();
    return frame.image;
  }

  /// Kimlik kartının ön ve arka yüzünü A4 dikey (2480×3508) beyaz sayfaya
  /// yan yana yerleştirir; JPEG (kalite 90) olarak [outPath]'e yazar.
  static Future<String> composeIdCard(
    String frontPath,
    String backPath,
    String outPath,
  ) async {
    const pageW = 2480.0;
    const pageH = 3508.0;
    const margin = 150.0;
    const gap = 100.0;
    const boxW = (pageW - 2 * margin - gap) / 2; // 1040

    ui.Image? front;
    ui.Image? back;
    ui.Image? result;
    cv.Mat? mat;
    cv.VecI32? params;
    try {
      front = await _decodeFile(frontPath);
      back = await _decodeFile(backPath);

      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.drawRect(
        const ui.Rect.fromLTWH(0, 0, pageW, pageH),
        ui.Paint()..color = const ui.Color(0xFFFFFFFF),
      );
      final border = ui.Paint()
        ..color = const ui.Color(0xFFC1C6D4)
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = 3;
      final imgPaint = ui.Paint()..filterQuality = ui.FilterQuality.high;
      final cards = [front, back];
      for (var i = 0; i < 2; i++) {
        final img = cards[i];
        final h = boxW * img.height / img.width;
        final left = margin + i * (boxW + gap);
        final dst = ui.Rect.fromLTWH(left, (pageH - h) / 2, boxW, h);
        canvas.drawImageRect(
          img,
          ui.Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
          dst,
          imgPaint,
        );
        canvas.drawRect(dst.inflate(1.5), border);
      }

      final picture = recorder.endRecording();
      result = await picture.toImage(pageW.toInt(), pageH.toInt());
      picture.dispose();
      final data = await result.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw Exception('Görüntü işlenemedi');
      final png = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );

      mat = await cv.imdecodeAsync(png, cv.IMREAD_COLOR);
      params = cv.VecI32.fromList([cv.IMWRITE_JPEG_QUALITY, 90]);
      final (ok, bytes) = await cv.imencodeAsync('.jpg', mat, params: params);
      if (!ok) throw Exception('Görüntü kodlanamadı');
      await File(outPath).writeAsBytes(bytes, flush: true);
      return outPath;
    } finally {
      front?.dispose();
      back?.dispose();
      result?.dispose();
      mat?.dispose();
      params?.dispose();
    }
  }

  /// JPEG üzerine filigran, çizim ve imza işler (bu sırayla), JPEG bayt döner.
  /// Hepsi boşsa girdi aynen döner.
  /// Stroke: genişlik görüntü genişliğine, noktalar görüntü boyutuna normalize.
  static Future<Uint8List> overlay(
    Uint8List jpg, {
    String watermark = '',
    double watermarkOpacity = 0.4,
    List<Stroke> strokes = const [],
    List<SignaturePlacement> signatures = const [],
  }) async {
    final text = watermark.trim();
    if (text.isEmpty && strokes.isEmpty && signatures.isEmpty) return jpg;

    ui.Image? image;
    ui.Image? result;
    cv.Mat? mat;
    cv.VecI32? params;
    try {
      final codec = await ui.instantiateImageCodec(jpg);
      final frame = await codec.getNextFrame();
      image = frame.image;
      codec.dispose();

      final w = image.width.toDouble();
      final h = image.height.toDouble();

      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.drawImage(image, ui.Offset.zero, ui.Paint());

      // Filigran: genişliğin ~%8'i font boyu, mavi, ortada −30°.
      if (text.isNotEmpty) {
        final painter = TextPainter(
          text: TextSpan(
            text: text,
            style: TextStyle(
              fontSize: w * 0.08,
              fontWeight: FontWeight.bold,
              color: ui.Color.fromRGBO(11, 107, 203, watermarkOpacity),
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        canvas.save();
        canvas.translate(w / 2, h / 2);
        canvas.rotate(-30 * math.pi / 180);
        painter.paint(
          canvas,
          ui.Offset(-painter.width / 2, -painter.height / 2),
        );
        canvas.restore();
        painter.dispose();
      }

      // Çizim: filigrandan sonra, yuvarlak uçlu çizgiler.
      for (final s in strokes) {
        if (s.points.isEmpty) continue;
        final paint = ui.Paint()
          ..color = ui.Color(s.color)
          ..strokeWidth = s.width * w
          ..strokeCap = ui.StrokeCap.round
          ..strokeJoin = ui.StrokeJoin.round
          ..style = ui.PaintingStyle.stroke;
        if (s.points.length == 1) {
          final p = s.points.first;
          canvas.drawPoints(ui.PointMode.points, [
            ui.Offset(p.dx * w, p.dy * h),
          ], paint);
          continue;
        }
        final path = ui.Path()
          ..moveTo(s.points.first.dx * w, s.points.first.dy * h);
        for (final p in s.points.skip(1)) {
          path.lineTo(p.dx * w, p.dy * h);
        }
        canvas.drawPath(path, paint);
      }

      // İmzalar: en üstte, şeffaf PNG.
      for (final sig in signatures) {
        final sigCodec = await ui.instantiateImageCodec(
          await File(sig.imagePath).readAsBytes(),
        );
        final sigFrame = await sigCodec.getNextFrame();
        final sigImg = sigFrame.image;
        sigCodec.dispose();
        final dw = sig.width * w;
        final dh = dw * sigImg.height / sigImg.width;
        canvas.save();
        canvas.translate(sig.cx * w, sig.cy * h);
        canvas.rotate(sig.turns * math.pi / 2);
        canvas.drawImageRect(
          sigImg,
          ui.Rect.fromLTWH(
            0,
            0,
            sigImg.width.toDouble(),
            sigImg.height.toDouble(),
          ),
          ui.Rect.fromCenter(center: ui.Offset.zero, width: dw, height: dh),
          ui.Paint()..filterQuality = ui.FilterQuality.high,
        );
        canvas.restore();
        sigImg.dispose();
      }

      final picture = recorder.endRecording();
      result = await picture.toImage(image.width, image.height);
      picture.dispose();
      final data = await result.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw Exception('Görüntü işlenemedi');
      final png = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );

      mat = await cv.imdecodeAsync(png, cv.IMREAD_COLOR);
      params = cv.VecI32.fromList([cv.IMWRITE_JPEG_QUALITY, 90]);
      final (ok, bytes) = await cv.imencodeAsync('.jpg', mat, params: params);
      if (!ok) throw Exception('Görüntü kodlanamadı');
      return bytes;
    } finally {
      image?.dispose();
      result?.dispose();
      mat?.dispose();
      params?.dispose();
    }
  }
}
