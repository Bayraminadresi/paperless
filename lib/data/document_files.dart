import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../ocr/ocr_service.dart';
import '../services.dart';
import 'models.dart';
import 'pdf_exporter.dart';

/// Bir belgenin PDF'ini ve tanınan metnini birlikte üretir.
class DocumentFiles {
  DocumentFiles._();

  /// PDF'in metin katmanı taşıdığını gösteren boş işaret dosyası.
  static const _marker = 'document.ocr';

  static Future<File> pdfOf(String scanId) async =>
      File(p.join((await Services.files.scanDir(scanId)).path, 'document.pdf'));

  /// [recognize] true ise sayfaların metnini tanır; [format] PDF ise metin
  /// PDF'e de gömülür. OCR başarısız olursa belge metinsiz yazılır.
  static Future<({String? text, bool failed})> write({
    required String scanId,
    required String format,
    required List<String> pagePaths,
    required bool recognize,
    void Function(int page)? onPage,
  }) async {
    List<OcrPageText>? pages;
    var failed = false;
    if (recognize) {
      try {
        pages = await Services.ocr.recognizePages(pagePaths, onPage: onPage);
      } catch (_) {
        failed = true;
      }
    }
    if (format == 'PDF') await _writePdf(scanId, pagePaths, pages);
    await _pruneOcrCache(pagePaths);
    return (
      text: pages?.map((e) => e.text).join('\n\n').trim(),
      failed: failed,
    );
  }

  /// Paylaşım için dosyaları belgenin adıyla geçici klasöre kopyalar
  /// (`Fatura.pdf`, birden çok görselde `Fatura (1).jpg`…). Önceki
  /// paylaşımın kopyaları silinir.
  static Future<List<String>> namedCopies(
    String title,
    List<String> sources,
  ) async {
    final dir = Directory(
      p.join((await getTemporaryDirectory()).path, 'share'),
    );
    if (await dir.exists()) await dir.delete(recursive: true);
    await dir.create(recursive: true);
    final name = safeFileName(title);
    return [
      for (var i = 0; i < sources.length; i++)
        (await File(sources[i]).copy(
          p.join(
            dir.path,
            '$name${sources.length > 1 ? ' (${i + 1})' : ''}'
            '${p.extension(sources[i])}',
          ),
        )).path,
    ];
  }

  /// Dosya adında olamayacak karakterleri atar; boş kalırsa "Belge".
  static String safeFileName(String title) {
    final name = title
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final short = name.length > 80 ? name.substring(0, 80).trim() : name;
    return short.isEmpty || short.startsWith('.') ? 'Belge' : short;
  }

  static bool _backfilling = false;

  /// Metni hiç tanınmamış belgeleri (OCR'ın kapatılabildiği eski sürümlerden)
  /// arka planda birer birer tanır: ana ekrandaki arama içeriklerini de
  /// bulsun. PDF'e metin katmanı da yazılır. Belge bu arada değiştirildiyse
  /// sonucu yazılmaz; bir sonraki açılışta yeniden denenir.
  static Future<void> backfillText() async {
    if (_backfilling) return;
    _backfilling = true;
    try {
      final scans = await Services.repo.listScans();
      for (final scan in scans.where((s) => s.ocrText == null)) {
        final paths = [
          for (final page in await Services.repo.getPages(scan.id))
            page.imagePath,
        ];
        if (paths.isEmpty || !paths.every((f) => File(f).existsSync())) {
          continue;
        }
        try {
          final pages = await Services.ocr.recognizePages(paths);
          final fresh = await Services.repo.getScan(scan.id);
          if (fresh == null || fresh.updatedAt != scan.updatedAt) continue;
          if (scan.format == 'PDF') await _writePdf(scan.id, paths, pages);
          await Services.repo.setOcrText(
            scan.id,
            pages.map((e) => e.text).join('\n\n').trim(),
            ifUpdatedAt: scan.updatedAt,
          );
        } catch (_) {
          // tanınamayan belge sonraki açılışta yeniden denenir
        }
      }
    } finally {
      _backfilling = false;
    }
  }

  /// Metni tanınmış ama PDF'i eski sürümden kalma (yalnız görüntü) mü?
  static Future<bool> needsTextLayer(ScanRec scan) async {
    if (scan.format != 'PDF' || (scan.ocrText ?? '').trim().isEmpty) {
      return false;
    }
    final dir = await Services.files.scanDir(scan.id);
    return !await File(p.join(dir.path, _marker)).exists();
  }

  static Future<void> addTextLayer(
    String scanId,
    List<String> pagePaths,
  ) async {
    await _writePdf(
      scanId,
      pagePaths,
      await Services.ocr.recognizePages(pagePaths),
    );
  }

  /// Belgede artık olmayan sayfaların OCR kayıtlarını siler.
  static Future<void> _pruneOcrCache(List<String> pagePaths) async {
    if (pagePaths.isEmpty) return;
    try {
      await OcrCache.prune(OcrCache.dirFor(pagePaths.first), {
        for (final path in pagePaths) await OcrCache.keyOf(path),
      });
    } catch (_) {}
  }

  static Future<void> _writePdf(
    String scanId,
    List<String> pagePaths,
    List<OcrPageText>? text,
  ) async {
    final pdf = await pdfOf(scanId);
    await PdfExporter.create(pagePaths, pdf, text: text);
    final marker = File(p.join(pdf.parent.path, _marker));
    if (text != null) {
      await marker.writeAsString('');
    } else if (await marker.exists()) {
      await marker.delete();
    }
  }
}
