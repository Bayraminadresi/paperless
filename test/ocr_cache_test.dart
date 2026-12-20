import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperless/ocr/ocr_service.dart';
import 'package:path/path.dart' as p;

void main() {
  test('OCR kaydı içerikle anahtarlanır, okunur ve budanır', () async {
    final dir = await Directory.systemTemp.createTemp('ocr_cache');
    addTearDown(() => dir.delete(recursive: true));
    final a = File(p.join(dir.path, 'page_0.jpg'))..writeAsBytesSync([1, 2]);
    final b = File(p.join(dir.path, 'page_1.jpg'))..writeAsBytesSync([3, 4]);
    const page = OcrPageText(
      text: 'Fatura\nTutar',
      lines: [
        OcrLine(
          text: 'Fatura',
          corners: [Offset(0, 0), Offset(.5, 0), Offset(.5, .1), Offset(0, .1)],
        ),
      ],
    );
    final ka = await OcrCache.keyOf(a.path);
    final kb = await OcrCache.keyOf(b.path);
    expect(ka, isNot(kb));
    await OcrCache.write(a.path, ka, page);
    await OcrCache.write(b.path, kb, page);

    // Ad değişse de (sayfa sırası) içerik aynıysa kayıt bulunur.
    final moved = a.renameSync(p.join(dir.path, 'page_5.jpg'));
    final got = await OcrCache.read(
      moved.path,
      await OcrCache.keyOf(moved.path),
    );
    expect(got!.text, 'Fatura\nTutar');
    expect(got.lines.single.corners[2], const Offset(.5, .1));

    // İçerik değişince (döndürme, imza) eski kayıt kullanılmaz.
    moved.writeAsBytesSync([9, 9, 9]);
    expect(
      await OcrCache.read(moved.path, await OcrCache.keyOf(moved.path)),
      isNull,
    );

    await OcrCache.prune(OcrCache.dirFor(b.path), {kb});
    expect(OcrCache.dirFor(b.path).listSync().length, 1);
  });
}
