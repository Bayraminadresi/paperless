import 'dart:io';

import 'package:path/path.dart' as p;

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
    return (
      text: pages?.map((e) => e.text).join('\n\n').trim(),
      failed: failed,
    );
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

  static Future<void> addTextLayer(String scanId, List<String> pagePaths) async {
    await _writePdf(
      scanId,
      pagePaths,
      await Services.ocr.recognizePages(pagePaths),
    );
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
