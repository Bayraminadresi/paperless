import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:paperless/scan/image_ops.dart';
import 'package:paperless/scan/session.dart';
import 'package:paperless/services.dart';
import 'package:paperless/ui/widgets/signature_placer.dart';
import 'package:uuid/uuid.dart';

/// Kaydedilmiş bir sayfaya imza yerleştirir. Uygula: imzalı JPEG oturum
/// klasörüne yazılır ve yolu `pop` ile döner. İptal: null döner.
class SignPageScreen extends StatefulWidget {
  const SignPageScreen({super.key, required this.pagePath});

  final String pagePath;

  @override
  State<SignPageScreen> createState() => _SignPageScreenState();
}

class _SignPageScreenState extends State<SignPageScreen> {
  final List<SignaturePlacement> _items = [];
  Size? _imageSize;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _loadSize();
  }

  Future<void> _loadSize() async {
    try {
      final codec = await ui.instantiateImageCodec(
        await File(widget.pagePath).readAsBytes(),
      );
      final frame = await codec.getNextFrame();
      final size = Size(
        frame.image.width.toDouble(),
        frame.image.height.toDouble(),
      );
      frame.image.dispose();
      codec.dispose();
      if (mounted) setState(() => _imageSize = size);
    } catch (e) {
      _snack('Görüntü açılamadı: $e');
    }
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  void _add(String path) {
    setState(() => _items.add(SignaturePlacement(imagePath: path)));
  }

  Future<void> _apply() async {
    if (_items.isEmpty || _saving) return;
    setState(() => _saving = true);
    try {
      final bytes = await File(widget.pagePath).readAsBytes();
      final out = await ImageOps.overlay(bytes, signatures: _items);
      final dir = await Services.files.sessionDir();
      final path =
          '${dir.path}${Platform.pathSeparator}signed_${const Uuid().v4()}.jpg';
      await File(path).writeAsBytes(out, flush: true);
      if (!mounted) return;
      Navigator.of(context).pop(path);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      _snack('Kaydedilemedi: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final size = _imageSize;
    return Scaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        backgroundColor: cs.surface,
        surfaceTintColor: Colors.transparent,
        title: const Text('İmzala'),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: size == null
                    ? const Center(child: CircularProgressIndicator())
                    : Center(
                        child: AspectRatio(
                          aspectRatio: size.width / size.height,
                          child: LayoutBuilder(
                            builder: (context, c) {
                              final box = Size(c.maxWidth, c.maxHeight);
                              return Stack(
                                fit: StackFit.expand,
                                children: [
                                  Image.file(
                                    File(widget.pagePath),
                                    fit: BoxFit.fill,
                                  ),
                                  SignaturePlacer(
                                    items: _items,
                                    pageSize: box,
                                    onChanged: () => setState(() {}),
                                  ),
                                ],
                              );
                            },
                          ),
                        ),
                      ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: SignatureStrip(onPick: _add),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 52,
                      child: OutlinedButton(
                        onPressed:
                            _saving ? null : () => Navigator.of(context).pop(),
                        child: const Text('İptal'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: SizedBox(
                      height: 52,
                      child: FilledButton(
                        onPressed: _items.isEmpty || _saving ? null : _apply,
                        child: _saving
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Text('Uygula'),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
