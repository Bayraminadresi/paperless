import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'book_detector.dart';
import 'continuous_scanner.dart' show ScanHint;
import 'page_signature.dart';

typedef GrayImage = ({Uint8List bytes, int width, int height});

/// Bir görüntüde bulunan kitap sayfaları (soldan sağa) ve özetleri.
class BookView {
  BookView(this.image, this.pages)
      : signatures = [
          for (final p in pages)
            PageSignature.fromLuma(
              image.bytes,
              image.width,
              image.height,
              image.width,
              p.text,
            ),
        ];

  final GrayImage image;
  final List<BookPage> pages;
  final List<PageSignature> signatures;

  static BookView of(GrayImage image) {
    final small = uprightGray(
      image.bytes,
      image.width,
      image.height,
      image.width,
      0,
      bookDetectSize,
    );
    return BookView(image, detectBook(small.bytes, small.width, small.height));
  }

  double _score(int i, PageSignature known) => known
      .matchIn(
        image.bytes,
        image.width,
        image.height,
        pages[i].text,
        first: signatures[i],
      )
      .overall;

  /// Az önce görülmüş [known] sayfaları hâlâ açık mı?
  bool shows(List<PageSignature> known) {
    if (known.isEmpty || pages.isEmpty) return false;
    if (known.length == 2 && pages.length == 2) {
      // Açık kitapta iki sayfa birlikte döner; karar da birlikte verilir.
      final left = _score(0, known[0]);
      if (left >= _sure) return true;
      final right = _score(1, known[1]);
      return right >= _sure || (left + right) / 2 >= _together;
    }
    for (var i = 0; i < pages.length; i++) {
      for (final k in known) {
        if (_score(i, k) >= _sure) return true;
      }
    }
    return false;
  }

  /// Eskiden çekilmiş [known] ile kesin aynı mı? Yanlış "aynı" kararı sayfa
  /// kaybettirir, fazladan sayfa ise silinebilir; bu yüzden katıdır.
  bool isRepeatOf(List<PageSignature> known) {
    if (known.length != pages.length || pages.isEmpty) return false;
    for (var i = 0; i < pages.length; i++) {
      if (_score(i, known[i]) < _repeat) return false;
    }
    return true;
  }

  static const double _sure = 0.82;
  static const double _together = 0.76;
  static const double _repeat = 0.78;
}

/// Kamera düzlemini dik çevirir ve uzun kenarı en çok [longest] olacak biçimde
/// küçültür. [turns]: saat yönünde çeyrek dönüş sayısı.
GrayImage uprightGray(
  Uint8List src,
  int width,
  int height,
  int stride,
  int turns,
  int longest,
) {
  final swap = turns.isOdd;
  final uw = swap ? height : width, uh = swap ? width : height;
  final k = math.max(1.0, math.max(uw, uh) / longest);
  final w = (uw / k).floor(), h = (uh / k).floor();
  final out = Uint8List(w * h);
  final half = k > 1.2 ? (k / 2).round() : 0;
  final lastX = width - 1, lastY = height - 1;
  for (var y = 0; y < h; y++) {
    final v = (y * k).toInt();
    for (var x = 0; x < w; x++) {
      final u = (x * k).toInt();
      int sx, sy;
      switch (turns % 4) {
        case 1:
          sx = v;
          sy = lastY - u;
        case 2:
          sx = lastX - u;
          sy = lastY - v;
        case 3:
          sx = lastX - v;
          sy = u;
        default:
          sx = u;
          sy = v;
      }
      if (half == 0) {
        out[y * w + x] = src[sy * stride + sx];
        continue;
      }
      final x2 = math.min(lastX, sx + half), y2 = math.min(lastY, sy + half);
      out[y * w + x] = (src[sy * stride + sx] +
              src[sy * stride + x2] +
              src[y2 * stride + sx] +
              src[y2 * stride + x2]) >>
          2;
    }
  }
  return (bytes: out, width: w, height: h);
}

/// Bir canlı karenin ayrı iş parçacığında çıkarılan sonucu.
class BookFrame {
  const BookFrame({
    required this.pages,
    required this.signatures,
    required this.showsLast,
    required this.steady,
  });

  final List<BookPage> pages;
  final List<PageSignature> signatures;

  /// Son çekilen sayfalar hâlâ açık.
  final bool showsLast;

  /// Önceki karedeki sayfalar yerinde duruyor (çevrilmiyor).
  final bool steady;
}

/// [analyzeBookFrame], ayrı iş parçacığında. Üst düzeyde durur: kapanış yalnız
/// parametreleri taşır.
Future<BookFrame> bookFrameInBackground(
  Uint8List luma,
  int width,
  int height,
  int stride,
  int turns,
  List<PageSignature> last,
  List<PageSignature> previous,
  List<BookPage> previousPages,
) =>
    Isolate.run(
      () => analyzeBookFrame(
        luma,
        width,
        height,
        stride,
        turns,
        last,
        previous,
        previousPages,
      ),
    );

/// Çekilen fotoğrafın sonucu.
class BookPhoto {
  const BookPhoto(
    this.pages,
    this.signatures, {
    required this.matchesLive,
    required this.repeatOf,
  });

  final List<BookPage> pages;
  final List<PageSignature> signatures;

  /// Fotoğraf, çekime karar verilen karedeki sayfaları gösteriyor.
  final bool matchesLive;

  /// Aynı sayfaların daha önceki açılımı ([BookScanner.known] sırası) ya da -1.
  final int repeatOf;
}

BookPhoto analyzeBookPhoto(
  GrayImage image,
  List<PageSignature> live,
  List<List<PageSignature>> known,
) {
  final view = BookView.of(image);
  return BookPhoto(
    view.pages,
    view.signatures,
    matchesLive: live.isEmpty || view.shows(live),
    repeatOf: known.indexWhere(view.isRepeatOf),
  );
}

Future<BookPhoto> bookPhotoInBackground(
  GrayImage image,
  List<PageSignature> live,
  List<List<PageSignature>> known,
) =>
    Isolate.run(() => analyzeBookPhoto(image, live, known));

BookFrame analyzeBookFrame(
  Uint8List luma,
  int width,
  int height,
  int stride,
  int turns,
  List<PageSignature> last,
  List<PageSignature> previous,
  List<BookPage> previousPages,
) {
  final view =
      BookView.of(uprightGray(luma, width, height, stride, turns, 1280));
  final showsLast = view.shows(last);
  return BookFrame(
    pages: view.pages,
    signatures: view.signatures,
    showsLast: showsLast,
    steady: !showsLast &&
        previous.length == view.pages.length &&
        (_inPlace(view.pages, previousPages) || view.shows(previous)),
  );
}

/// Sayfalar önceki karedeki yerinde mi? Çevrilen yaprak yerinde durmaz.
bool _inPlace(List<BookPage> a, List<BookPage> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    for (var k = 0; k < 4; k++) {
      if ((a[i].text[k] - b[i].text[k]).distance > 0.04) return false;
    }
  }
  return true;
}

/// Açık kitabın akışı: iki sayfa durunca çek, çevrilmesini bekle, yeniden çek.
/// Kamera ve arayüz bilmez.
class BookScanner {
  static const int stillMs = 600;

  /// Tek sayfa görünüyorsa öteki çoğu kez henüz bulunamamıştır; biraz bekle.
  static const int singleStillMs = 1800;
  static const int _maxRejects = 2;

  bool paused = false;

  /// Çekilmiş açılımlar: sayfa kimlikleri ve özetleri.
  final List<(List<String>, List<PageSignature>)> _spreads = [];
  List<PageSignature> last = const [];
  List<PageSignature> previous = const [];
  List<BookPage> previousPages = const [];
  int _stillSince = -1;
  int _rejects = 0;

  bool get retrying => _rejects > 0;

  /// Son çekim kararında kaç sayfa görünüyordu.
  int expected = 0;

  ScanHint onFrame(int nowMs, BookFrame frame) {
    if (paused) {
      resetStillness();
      return ScanHint.paused;
    }
    if (frame.pages.isEmpty) {
      resetStillness();
      return ScanHint.searching;
    }
    if (frame.showsLast) {
      resetStillness();
      _rejects = 0;
      return ScanHint.turnPage;
    }
    previous = frame.signatures;
    previousPages = frame.pages;
    if (!frame.steady || _stillSince < 0) {
      _stillSince = nowMs;
      return ScanHint.holdStill;
    }
    final wait = frame.pages.length == 2 ? stillMs : singleStillMs;
    if (nowMs - _stillSince < wait) return ScanHint.holdStill;
    expected = frame.pages.length;
    return ScanHint.capture;
  }

  void resetStillness() {
    previous = const [];
    previousPages = const [];
    _stillSince = -1;
  }

  List<List<PageSignature>> get known => [for (final s in _spreads) s.$2];

  /// [known] içindeki açılımın ilk sayfasının kimliği.
  String idOf(int spread) => _spreads[spread].$1.first;

  /// [photo] kalıcı özet, [live] hâlâ kadrajda duran görüntünün özeti.
  void captured(
    List<String> pageIds,
    List<PageSignature> photo,
    List<PageSignature> live,
  ) {
    if (pageIds.isNotEmpty) _spreads.add((pageIds, photo));
    skip(live.isEmpty ? photo : live);
  }

  /// Bu sayfalar zaten var: yeniden çekme, çevrilmesini bekle.
  void skip(List<PageSignature> signatures) {
    last = signatures;
    _rejects = 0;
    resetStillness();
  }

  /// Çekim bulanık ya da eksik. Yeniden denenecekse true.
  bool reject() {
    resetStillness();
    if (_rejects >= _maxRejects) return false;
    _rejects++;
    return true;
  }

  /// Silinen sayfalar yeniden taranabilsin.
  void keepOnly(Iterable<String> pageIds) {
    final ids = pageIds.toSet();
    final before = _spreads.length;
    _spreads.removeWhere((s) => !s.$1.any(ids.contains));
    if (_spreads.length != before) last = const [];
  }
}
