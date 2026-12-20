import 'package:flutter_test/flutter_test.dart';
import 'package:paperless/data/scan_repo.dart';

void main() {
  test('arama Türkçe büyük/küçük harfi ve satır sonlarını eşler', () {
    expect(ScanRepo.searchKey('İSTANBUL'), 'istanbul');
    expect(ScanRepo.searchKey('IŞIK'), 'ışık');
    expect(ScanRepo.searchKey('ÇÖĞÜ'), 'çöğü');
    expect(ScanRepo.searchKey('Fatura\n  tutarı'), 'fatura tutarı');
    expect(ScanRepo.searchKey('Elektrik FATURASI').contains(ScanRepo.searchKey('faturası')), isTrue);
  });
}
