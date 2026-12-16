import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:paperless/data/models.dart';
import 'package:paperless/scan/session.dart';
import 'package:paperless/services.dart';

/// Sayfa üstünde imza yerleştirici. Tek parmak sürükleme seçili imzayı
/// taşır (cx/cy 0–1), iki parmak ölçek genişliği değiştirir (0.05–1.0).
/// Dokunulan imza seçilir, köşesindeki ✕ listeden siler.
/// [editable] false ise yalnız gösterim (dokunma yok).
class SignaturePlacer extends StatefulWidget {
  const SignaturePlacer({
    super.key,
    required this.items,
    required this.pageSize,
    required this.onChanged,
    this.editable = true,
  });

  final List<SignaturePlacement> items;
  final Size pageSize;
  final VoidCallback onChanged;
  final bool editable;

  @override
  State<SignaturePlacer> createState() => _SignaturePlacerState();
}

class _SignaturePlacerState extends State<SignaturePlacer> {
  /// PNG yolu → yükseklik/genişlik oranı.
  static final Map<String, double> _aspects = {};

  int? _selected;
  double _startWidth = 0.35;

  @override
  void initState() {
    super.initState();
    _loadAspects();
  }

  @override
  void didUpdateWidget(covariant SignaturePlacer oldWidget) {
    super.didUpdateWidget(oldWidget);
    _loadAspects();
    if (_selected != null && _selected! >= widget.items.length) {
      _selected = null;
    }
    if (!widget.editable) _selected = null;
  }

  Future<void> _loadAspects() async {
    for (final it in widget.items) {
      if (_aspects.containsKey(it.imagePath)) continue;
      try {
        final codec = await ui.instantiateImageCodec(
          await File(it.imagePath).readAsBytes(),
        );
        final frame = await codec.getNextFrame();
        _aspects[it.imagePath] = frame.image.height / frame.image.width;
        frame.image.dispose();
        codec.dispose();
        if (mounted) setState(() {});
      } catch (_) {
        _aspects[it.imagePath] = 0.4;
      }
    }
  }

  Rect _rectOf(SignaturePlacement it) {
    final w = it.width * widget.pageSize.width;
    final h = w * (_aspects[it.imagePath] ?? 0.4);
    return Rect.fromCenter(
      center: Offset(
        it.cx * widget.pageSize.width,
        it.cy * widget.pageSize.height,
      ),
      width: it.turns.isOdd ? h : w,
      height: it.turns.isOdd ? w : h,
    );
  }

  /// En üstteki (son eklenen) imzadan başlayarak noktadaki imzayı bulur.
  int? _hit(Offset p) {
    for (var i = widget.items.length - 1; i >= 0; i--) {
      if (_rectOf(widget.items[i]).inflate(8).contains(p)) return i;
    }
    return null;
  }

  void _onTapUp(TapUpDetails d) {
    setState(() => _selected = _hit(d.localPosition));
  }

  void _onScaleStart(ScaleStartDetails d) {
    final hit = _hit(d.localFocalPoint);
    if (d.pointerCount <= 1 || _selected == null) {
      setState(() => _selected = hit);
    }
    final sel = _selected;
    if (sel != null) _startWidth = widget.items[sel].width;
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    final sel = _selected;
    if (sel == null) return;
    final it = widget.items[sel];
    setState(() {
      it.cx = (it.cx + d.focalPointDelta.dx / widget.pageSize.width)
          .clamp(0.0, 1.0);
      it.cy = (it.cy + d.focalPointDelta.dy / widget.pageSize.height)
          .clamp(0.0, 1.0);
      if (d.pointerCount >= 2) {
        it.width = (_startWidth * d.scale).clamp(0.05, 1.0);
      }
    });
    widget.onChanged();
  }

  void _remove(int i) {
    setState(() {
      widget.items.removeAt(i);
      _selected = null;
    });
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final children = <Widget>[];
    for (var i = 0; i < widget.items.length; i++) {
      final it = widget.items[i];
      final r = _rectOf(it);
      final selected = widget.editable && _selected == i;
      children.add(
        Positioned.fromRect(
          rect: r,
          child: IgnorePointer(
            child: Container(
              decoration: selected
                  ? BoxDecoration(
                      border: Border.all(color: cs.primary, width: 1.5),
                    )
                  : null,
              child: RotatedBox(
                quarterTurns: it.turns,
                child: Image.file(
                  File(it.imagePath),
                  fit: BoxFit.fill,
                  gaplessPlayback: true,
                ),
              ),
            ),
          ),
        ),
      );
      if (selected) {
        children.add(
          Positioned(
            left: r.right - 16,
            top: r.top - 16,
            child: GestureDetector(
              onTap: () => _remove(i),
              child: Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: cs.error,
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.close, size: 18, color: cs.onError),
              ),
            ),
          ),
        );
      }
    }

    final stack = Stack(clipBehavior: Clip.none, children: children);
    if (!widget.editable) return IgnorePointer(child: stack);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapUp: _onTapUp,
      onScaleStart: _onScaleStart,
      onScaleUpdate: _onScaleUpdate,
      child: SizedBox.fromSize(size: widget.pageSize, child: stack),
    );
  }
}

/// Kayıtlı imzaların yatay küçük resim şeridi. Dokununca [onPick] çağrılır.
class SignatureStrip extends StatelessWidget {
  const SignatureStrip({super.key, required this.onPick});

  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ValueListenableBuilder<int>(
      valueListenable: Services.repo.signatureChanges,
      builder: (context, _, _) => FutureBuilder<List<SignatureRec>>(
        future: Services.repo.listSignatures(),
        builder: (context, snap) {
          if (!snap.hasData) {
            return const SizedBox(
              height: 72,
              child: Center(child: CircularProgressIndicator()),
            );
          }
          final sigs = snap.data!;
          if (sigs.isEmpty) {
            return SizedBox(
              height: 72,
              child: Center(
                child: Text(
                  "İmzan yok. Ayarlar → İmzalarım'dan ekle.",
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
                ),
              ),
            );
          }
          return SizedBox(
            height: 72,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: sigs.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, i) => InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => onPick(sigs[i].imagePath),
                child: Container(
                  width: 108,
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F2F4),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Image.file(
                    File(sigs[i].imagePath),
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) =>
                        const Icon(Icons.broken_image_outlined),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
