import 'package:flutter_test/flutter_test.dart';
import 'package:paperless/data/document_files.dart';

void main() {
  test('paylaşılan dosyanın adı belgenin adından gelir', () {
    expect(DocumentFiles.safeFileName('Fatura 2026-12-20'), 'Fatura 2026-12-20');
    expect(DocumentFiles.safeFileName('a/b:c?'), 'a_b_c_');
    expect(DocumentFiles.safeFileName('  çok   boşluk  '), 'çok boşluk');
    expect(DocumentFiles.safeFileName('   '), 'Belge');
    expect(DocumentFiles.safeFileName('.gizli'), 'Belge');
    expect(DocumentFiles.safeFileName('x' * 200).length, 80);
  });
}
