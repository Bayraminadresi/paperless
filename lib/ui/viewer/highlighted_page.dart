import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:paperless/data/search_hits.dart';
import 'package:paperless/ocr/ocr_service.dart';
import 'package:paperless/services.dart';

/// Sayfa görüntüsü; [query] verilirse sayfadaki metin tanınır ve kelimenin
/// geçtiği yerler sarı kutuyla işaretlenir. Tanıma sayfa başına bir kez
/// yapılır ve sonuç saklanır.
class HighlightedPage extends StatefulWidget {
  const HighlightedPage({super.key, required this.path, this.query});

  final String path;
  final String? query;

  static final _lines = <String, Future<List<OcrLine>>>{};

  @override
  State<HighlightedPage> createState() => _HighlightedPageState();
}

class _HighlightedPageState extends State<HighlightedPage> {
  Size? _size;
  List<List<Offset>> _boxes = const [];

  @override
  void initState() {
    super.initState();
    final q = widget.query;
    if (q != null && foldQuery(q).isNotEmpty) _find(q);
  }

  Future<void> _find(String query) async {
    final Size size;
    final List<OcrLine> lines;
    try {
      size = await _imageSize();
      // Döndürülen sayfa aynı dosyaya yazılır: anahtar değişiklik zamanını da
      // içerir ki eski konumlar kullanılmasın.
      final file = File(widget.path);
      final key =
          '${widget.path}@${file.lastModifiedSync().microsecondsSinceEpoch}';
      lines = await HighlightedPage._lines.putIfAbsent(
        key,
        () => Services.ocr
            .recognizePages([widget.path])
            .then((p) => p.first.lines)
            .catchError((_) => <OcrLine>[]),
      );
    } catch (_) {
      return; // görüntü okunamadı: işaretsiz gösterilir
    }
    final q = foldQuery(query);
    final boxes = <List<Offset>>[];
    for (final line in lines) {
      final (folded, _) = foldWithMap(line.text);
      final n = folded.length;
      if (n == 0) continue;
      for (
        var at = folded.indexOf(q);
        at >= 0;
        at = folded.indexOf(q, at + 1)
      ) {
        // Satırın içinde kelimenin payı kadar dilim (harfler eşit genişlikte
        // sayılır; yakın bir yaklaşım).
        final a = at / n, b = ((at + q.length) / n).clamp(0.0, 1.0);
        final c = line.corners;
        Offset lerp(Offset p, Offset r, double t) => p + (r - p) * t;
        boxes.add([
          lerp(c[0], c[1], a),
          lerp(c[0], c[1], b),
          lerp(c[3], c[2], b),
          lerp(c[3], c[2], a),
        ]);
      }
    }
    if (!mounted) return;
    setState(() {
      _size = size;
      _boxes = boxes;
    });
  }

  Future<Size> _imageSize() async {
    final done = Completer<Size>();
    final stream = FileImage(File(widget.path))
        .resolve(ImageConfiguration.empty);
    late ImageStreamListener l;
    l = ImageStreamListener(
      (info, _) {
        done.complete(
          Size(info.image.width.toDouble(), info.image.height.toDouble()),
        );
        stream.removeListener(l);
      },
      onError: (e, _) {
        done.completeError(e);
        stream.removeListener(l);
      },
    );
    stream.addListener(l);
    return done.future;
  }

  @override
  Widget build(BuildContext context) {
    final image = Image.file(File(widget.path), fit: BoxFit.contain);
    final size = _size;
    if (size == null || _boxes.isEmpty) return image;
    return AspectRatio(
      aspectRatio: size.width / size.height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Image.file(File(widget.path), fit: BoxFit.fill),
          CustomPaint(painter: _BoxPainter(_boxes)),
        ],
      ),
    );
  }
}

class _BoxPainter extends CustomPainter {
  const _BoxPainter(this.boxes);

  final List<List<Offset>> boxes;

  @override
  void paint(Canvas canvas, Size size) {
    final fill = Paint()..color = const Color(0x66FFD54F);
    final edge = Paint()
      ..color = const Color(0xFFFFA000)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    for (final box in boxes) {
      // Kutu biraz büyütülür: harflerin üstü ve altı da içinde kalsın.
      final center = box.reduce((a, b) => a + b) / 4;
      final path = ui.Path()
        ..addPolygon([
          for (final p in box)
            Offset(
              (center.dx + (p.dx - center.dx) * 1.08) * size.width,
              (center.dy + (p.dy - center.dy) * 1.3) * size.height,
            ),
        ], true);
      canvas.drawPath(path, fill);
      canvas.drawPath(path, edge);
    }
  }

  @override
  bool shouldRepaint(_BoxPainter old) => old.boxes != boxes;
}
