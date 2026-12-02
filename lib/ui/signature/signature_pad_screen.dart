import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:paperless/services.dart';
import 'package:uuid/uuid.dart';

/// Parmakla imza çizilen ekran. Kaydet: şeffaf arka planlı, imzaya sıkı
/// kırpılmış PNG → `signaturesDir()/<uuid>.png` → `createSignature` → pop(true).
class SignaturePadScreen extends StatefulWidget {
  const SignaturePadScreen({super.key});

  @override
  State<SignaturePadScreen> createState() => _SignaturePadScreenState();
}

class _InkStroke {
  _InkStroke(this.color, Offset first) : points = [first];

  final int color;
  final List<Offset> points;
}

class _SignaturePadScreenState extends State<SignaturePadScreen> {
  static const List<int> _inkColors = [0xFF191C1D, 0xFF0B6BCB];
  static const double _strokeWidth = 3.5;
  static const double _padding = 16;
  static const double _scale = 3;

  final List<_InkStroke> _strokes = [];
  int _ink = _inkColors.first;
  bool _saving = false;

  void _start(Offset p) => setState(() => _strokes.add(_InkStroke(_ink, p)));

  void _extend(Offset p) {
    if (_strokes.isEmpty) return;
    setState(() => _strokes.last.points.add(p));
  }

  void _undo() {
    if (_strokes.isEmpty) return;
    setState(() => _strokes.removeLast());
  }

  void _clear() => setState(() => _strokes.clear());

  Future<void> _save() async {
    if (_strokes.isEmpty || _saving) return;
    setState(() => _saving = true);
    ui.Image? image;
    try {
      // Tüm noktaların sınırlayıcı kutusu + dolgu.
      var minX = double.infinity, minY = double.infinity;
      var maxX = -double.infinity, maxY = -double.infinity;
      for (final s in _strokes) {
        for (final p in s.points) {
          minX = math.min(minX, p.dx);
          minY = math.min(minY, p.dy);
          maxX = math.max(maxX, p.dx);
          maxY = math.max(maxY, p.dy);
        }
      }
      minX -= _padding;
      minY -= _padding;
      maxX += _padding;
      maxY += _padding;
      final w = ((maxX - minX) * _scale).ceil();
      final h = ((maxY - minY) * _scale).ceil();

      // Arka plan boyanmaz → şeffaf.
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.scale(_scale);
      canvas.translate(-minX, -minY);
      _paintStrokes(canvas, _strokes);
      final picture = recorder.endRecording();
      image = await picture.toImage(w, h);
      picture.dispose();
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw Exception('PNG üretilemedi');

      final id = const Uuid().v4();
      final dir = await Services.files.signaturesDir();
      final path = '${dir.path}${Platform.pathSeparator}$id.png';
      await File(path).writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        flush: true,
      );
      await Services.repo.createSignature(id, path);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('İmza kaydedilemedi')),
      );
    } finally {
      image?.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        backgroundColor: cs.surface,
        surfaceTintColor: Colors.transparent,
        title: const Text('İmza çiz'),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Column(
            children: [
              Expanded(
                child: Center(
                  child: AspectRatio(
                    aspectRatio: 3 / 2,
                    child: Container(
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: cs.outlineVariant),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onPanStart: (d) => _start(d.localPosition),
                          onPanUpdate: (d) => _extend(d.localPosition),
                          child: CustomPaint(
                            painter: _PadPainter(_strokes),
                            child: _strokes.isEmpty
                                ? const Center(
                                    child: Text(
                                      'Buraya imzanı çiz',
                                      style: TextStyle(color: Color(0xFF8A8F98)),
                                    ),
                                  )
                                : const SizedBox.expand(),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  for (final c in _inkColors)
                    Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: GestureDetector(
                        onTap: () => setState(() => _ink = c),
                        child: Container(
                          width: 44,
                          height: 44,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: _ink == c ? cs.outline : Colors.transparent,
                              width: 2,
                            ),
                          ),
                          child: Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: Color(c),
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      ),
                    ),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: _strokes.isEmpty ? null : _undo,
                    icon: const Icon(Icons.undo),
                    label: const Text('Geri al'),
                  ),
                  TextButton.icon(
                    onPressed: _strokes.isEmpty ? null : _clear,
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Temizle'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                height: 56,
                child: FilledButton.icon(
                  onPressed: _strokes.isEmpty || _saving ? null : _save,
                  icon: _saving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.check),
                  label: const Text('Kaydet'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

void _paintStrokes(Canvas canvas, List<_InkStroke> strokes) {
  for (final s in strokes) {
    final paint = Paint()
      ..color = Color(s.color)
      ..strokeWidth = _SignaturePadScreenState._strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    if (s.points.length == 1) {
      canvas.drawPoints(ui.PointMode.points, s.points, paint);
      continue;
    }
    final path = Path()..moveTo(s.points.first.dx, s.points.first.dy);
    for (final p in s.points.skip(1)) {
      path.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(path, paint);
  }
}

class _PadPainter extends CustomPainter {
  _PadPainter(this.strokes);

  final List<_InkStroke> strokes;

  @override
  void paint(Canvas canvas, Size size) => _paintStrokes(canvas, strokes);

  @override
  bool shouldRepaint(covariant _PadPainter oldDelegate) => true;
}
