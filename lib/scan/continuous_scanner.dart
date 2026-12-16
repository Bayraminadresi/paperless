import 'dart:ui' show Offset;

import 'page_signature.dart';

enum ScanHint {
  paused,

  /// Kadrajda sayfa yok.
  searching,

  /// Yeni sayfa var ama henüz sabit değil.
  holdStill,

  /// Sayfa yeni ve sabit: şimdi çek.
  capture,

  /// Son çekilen sayfa hâlâ kadrajda.
  turnPage,

  /// Daha önce çekilmiş başka bir sayfa.
  alreadyScanned,
}

/// Sürekli taramanın karar mantığı: hangi karede çekim yapılacağını söyler.
/// Kamera ve arayüz bilmez.
class ContinuousScanner {
  static const int stillMs = 700;

  /// Sayfa bu kadar kare görünmezse "değişti" sayılır.
  static const int _lostFrames = 3;

  /// Aynı sayfanın çekimi bu kadar kez kötü çıkarsa sonuncusu yine de alınır.
  static const int _maxRejects = 2;

  bool paused = false;

  final Map<String, PageSignature> _pages = {};
  String? _lastId;

  /// Son çekimden beri sayfa gerçekten değişti mi? Değişmeden yeniden çekilmez.
  bool _changed = true;
  int _missing = 0;

  List<Offset>? _refQuad;
  PageSignature? _refSignature;
  int _stillSince = 0;

  PageSignature? _rejected;
  int _rejects = 0;

  /// Kadrajdaki sayfanın son çekimi kötü çıktı, yeniden denenecek.
  bool get retrying => _retrying;
  bool _retrying = false;

  /// [ScanHint.alreadyScanned] için eşleşen sayfanın kimliği.
  String? get matchedId => _matchedId;
  String? _matchedId;

  /// Son karede görülen sayfa; elle çekimde de kullanılır.
  PageSignature? get current => _current;
  PageSignature? _current;

  ScanHint onFrame(int nowMs, List<Offset>? quad, PageSignature? signature) {
    _current = signature;
    if (paused) {
      resetStillness();
      return ScanHint.paused;
    }
    if (quad == null || signature == null) {
      resetStillness();
      if (++_missing >= _lostFrames) _changed = true;
      return ScanHint.searching;
    }
    _missing = 0;

    final last = _pages[_lastId];
    if (last != null) {
      final match = signature.compare(last);
      if (match.isDifferent) _changed = true;
      if (match.isSame) _changed = false;
      if (!_changed) {
        resetStillness();
        return ScanHint.turnPage;
      }
    }

    final refQuad = _refQuad, refSignature = _refSignature;
    if (refQuad == null ||
        refSignature == null ||
        !_closeTo(refQuad, quad) ||
        !signature.compare(refSignature).isStill) {
      _refQuad = quad;
      _refSignature = signature;
      _stillSince = nowMs;
      _matchedId = null;
      final rejected = _rejected;
      _retrying = rejected != null && signature.compare(rejected).looksSame;
      return ScanHint.holdStill;
    }
    // Sayfa kıpırdamadıkça eşleşme de değişmez; yeniden arama.
    if (_matchedId != null) return ScanHint.alreadyScanned;
    if (nowMs - _stillSince < stillMs) return ScanHint.holdStill;

    for (final e in _pages.entries) {
      if (e.key != _lastId && signature.compare(e.value).isSame) {
        _matchedId = e.key;
        return ScanHint.alreadyScanned;
      }
    }
    return ScanHint.capture;
  }

  static bool _closeTo(List<Offset> a, List<Offset> b) {
    for (var i = 0; i < 4; i++) {
      if ((a[i].dx - b[i].dx).abs() >= 0.02 ||
          (a[i].dy - b[i].dy).abs() >= 0.02) {
        return false;
      }
    }
    return true;
  }

  void resetStillness() {
    _refQuad = null;
    _refSignature = null;
    _matchedId = null;
  }

  /// Çekilen sayfa oturuma eklendi.
  void captured(String pageId, PageSignature signature) {
    _pages[pageId] = signature;
    _lastId = pageId;
    _changed = false;
    _rejected = null;
    _rejects = 0;
    _retrying = false;
    resetStillness();
  }

  /// Çekim bulanık ya da sayfa çevrilirken yapılmış. Yeniden denenecekse true.
  bool reject(PageSignature signature) {
    final before = _rejected;
    final samePage = before != null && signature.compare(before).looksSame;
    _rejects = samePage ? _rejects + 1 : 1;
    _rejected = signature;
    resetStillness();
    return _rejects <= _maxRejects;
  }

  /// Silinen sayfalar yeniden taranabilsin.
  void keepOnly(Iterable<String> pageIds) {
    final ids = pageIds.toSet();
    _pages.removeWhere((id, _) => !ids.contains(id));
  }
}
