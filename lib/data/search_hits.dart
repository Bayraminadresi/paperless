/// Aranan kelimenin belgenin tanınan metninde geçtiği yerler.
///
/// Belge metni sayfaların metninin boş satırla (`\n\n`) birleşimidir; ML Kit
/// sayfa içinde blokları tek satır sonuyla ayırdığı için sayfa numarası bu
/// ayraçtan çıkarılır.
class SearchHit {
  /// 1'den başlayan sayfa numarası.
  final int page;
  final String before;
  final String match;
  final String after;

  const SearchHit({
    required this.page,
    required this.before,
    required this.match,
    required this.after,
  });
}

/// Tek karakterin aramadaki biçimi: Türkçe küçük harf, boşluk tek boşluk.
String foldChar(String c) {
  if (c == 'I') return 'ı';
  if (c == 'İ') return 'i';
  if (c.trim().isEmpty) return ' ';
  final l = c.toLowerCase();
  return l.length == 1 ? l : l[0];
}

/// [text] içinde yan yana boşluklar teke indirilmiş, harfleri katlanmış
/// biçim ve her katlanmış karakterin asıl metindeki yeri.
(String, List<int>) foldWithMap(String text) {
  final out = StringBuffer();
  final map = <int>[];
  var lastSpace = true; // baştaki boşluklar atılır
  for (var i = 0; i < text.length; i++) {
    final f = foldChar(text[i]);
    if (f == ' ') {
      if (lastSpace) continue;
      lastSpace = true;
    } else {
      lastSpace = false;
    }
    out.write(f);
    map.add(i);
  }
  return (out.toString(), map);
}

String foldQuery(String q) => foldWithMap(q).$1.trim();

/// [text] içinde [query]'nin geçtiği yerler, en çok [max] tane.
List<SearchHit> findHits(String text, String query, {int max = 50}) {
  final q = foldQuery(query);
  if (q.isEmpty || text.isEmpty) return const [];
  final (folded, map) = foldWithMap(text);
  // Sayfa başlangıçları (asıl metinde).
  final starts = <int>[0];
  for (var i = text.indexOf('\n\n'); i >= 0; i = text.indexOf('\n\n', i + 2)) {
    starts.add(i + 2);
  }
  int pageOf(int pos) {
    var p = 0;
    while (p + 1 < starts.length && starts[p + 1] <= pos) {
      p++;
    }
    return p;
  }

  final hits = <SearchHit>[];
  for (
    var at = folded.indexOf(q);
    at >= 0 && hits.length < max;
    at = folded.indexOf(q, at + q.length)
  ) {
    final s = map[at], e = map[at + q.length - 1] + 1;
    final p = pageOf(s);
    final pageStart = starts[p];
    final pageEnd = p + 1 < starts.length ? starts[p + 1] - 2 : text.length;
    hits.add(
      SearchHit(
        page: p + 1,
        before: _clip(text.substring(pageStart, s), fromEnd: true),
        match: _flat(text.substring(s, e)),
        after: _clip(text.substring(e, pageEnd.clamp(e, text.length))),
      ),
    );
  }
  return hits;
}

String _flat(String s) => s.replaceAll(RegExp(r'\s+'), ' ');

/// Kelimenin çevresinden ~[n] karakter, kelime ortasından kesmeden.
String _clip(String s, {bool fromEnd = false, int n = 48}) {
  var t = _flat(s);
  if (t.length <= n) return fromEnd ? t.trimLeft() : t.trimRight();
  if (fromEnd) {
    t = t.substring(t.length - n);
    final sp = t.indexOf(' ');
    if (sp >= 0 && sp < 12) t = t.substring(sp + 1);
    return '…$t';
  }
  t = t.substring(0, n);
  final sp = t.lastIndexOf(' ');
  if (sp > n - 12) t = t.substring(0, sp);
  return '$t…';
}
