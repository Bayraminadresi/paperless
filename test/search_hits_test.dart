import 'package:flutter_test/flutter_test.dart';
import 'package:paperless/data/search_hits.dart';

void main() {
  test('sayfa numarası ve çevresi', () {
    const text =
        'Birinci sayfa\nmerhaba dünya\n\nİkinci sayfa\nELEKTRİK FATURASI tutarı 120 TL\n\nÜçüncü';
    final hits = findHits(text, 'faturası');
    expect(hits.length, 1);
    expect(hits.first.page, 2);
    expect(hits.first.match, 'FATURASI');
    expect(hits.first.before, 'İkinci sayfa ELEKTRİK ');
    expect(hits.first.after, ' tutarı 120 TL');
  });
  test('Türkçe harf ve satır sonu', () {
    const text = 'İSTANBUL\n\nankara ve istanbul\nyolu';
    final hits = findHits(text, 'istanbul');
    expect(hits.map((h) => h.page), [1, 2]);
    expect(findHits(text, 'istanbul yolu').single.match, 'istanbul yolu');
    expect(findHits(text, 'izmir'), isEmpty);
  });
}
