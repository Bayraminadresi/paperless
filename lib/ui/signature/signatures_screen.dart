import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:paperless/data/models.dart';
import 'package:paperless/services.dart';
import 'package:paperless/ui/signature/signature_pad_screen.dart';
import 'package:paperless/ui/widgets/confirm_dialog.dart';

/// Ayarlar → İmza → İmzalarım: kayıtlı imzaların ızgarası.
class SignaturesScreen extends StatelessWidget {
  const SignaturesScreen({super.key});

  Future<void> _delete(BuildContext context, SignatureRec sig) async {
    final ok = await showConfirmDialog(context, 'Bu imza silinsin mi?');
    if (!ok) return;
    await Services.repo.deleteSignature(sig.id);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        backgroundColor: cs.surface,
        surfaceTintColor: Colors.transparent,
        title: const Text('İmzalarım'),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const SignaturePadScreen()),
        ),
        icon: const Icon(Icons.add),
        label: const Text('Yeni imza'),
      ),
      body: ValueListenableBuilder<int>(
        valueListenable: Services.repo.signatureChanges,
        builder: (context, _, _) => FutureBuilder<List<SignatureRec>>(
          future: Services.repo.listSignatures(),
          builder: (context, snap) {
            if (!snap.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final sigs = snap.data!;
            if (sigs.isEmpty) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text(
                    'Henüz imzan yok. Yeni imza ekleyebilirsin.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                ),
              );
            }
            return GridView.builder(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childAspectRatio: 3 / 2,
              ),
              itemCount: sigs.length,
              itemBuilder: (context, i) {
                final sig = sigs[i];
                return Stack(
                  children: [
                    Positioned.fill(
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF1F2F4),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Image.file(
                          File(sig.imagePath),
                          fit: BoxFit.contain,
                          errorBuilder: (_, _, _) =>
                              const Icon(Icons.broken_image_outlined),
                        ),
                      ),
                    ),
                    Positioned(
                      top: 0,
                      right: 0,
                      child: IconButton(
                        icon: const Icon(Icons.close, size: 20),
                        tooltip: 'Sil',
                        onPressed: () => _delete(context, sig),
                      ),
                    ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }
}
