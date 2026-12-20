import 'dart:ffi' as ffi;
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset;

import 'package:opencv_dart/opencv_dart.dart' as cv;

import 'paper_check.dart';
import 'session.dart' show EditFilter;

class CvService {
  /// Kırpmasız sayfa: görüntünün dört köşesi.
  static const List<Offset> fullPage = [
    Offset(0, 0),
    Offset(1, 0),
    Offset(1, 1),
    Offset(0, 1),
  ];

  CvService._();

  /// Belge köşelerini bulur: normalize (0–1), sıra: sol-üst, sağ-üst, sağ-alt, sol-alt.
  /// Bulunamazsa null.
  static Future<List<Offset>?> detectQuad(String imagePath) async {
    cv.Mat? src;
    cv.Mat? small;
    cv.Mat? gray;
    try {
      src = await cv.imreadAsync(imagePath);
      if (src.isEmpty) return null;

      // En uzun kenar 800'e küçült.
      final longest = src.cols > src.rows ? src.cols : src.rows;
      final scale = longest > 800 ? 800 / longest : 1.0;
      final w = (src.cols * scale).round();
      final h = (src.rows * scale).round();
      small = scale < 1.0
          ? await cv.resizeAsync(src, (w, h), interpolation: cv.INTER_AREA)
          : src;

      gray = await cv.cvtColorAsync(small, cv.COLOR_BGR2GRAY);
      return await _findQuad(gray, w, h);
    } finally {
      if (small != null && !identical(small, src)) small.dispose();
      src?.dispose();
      gray?.dispose();
    }
  }

  /// Canlı akış için: kamera Y (gri) düzleminden köşe bulur. Normalize (0–1),
  /// sensör yönünde (döndürme çağıranda). [rowStride] ≠ [width] ise satırlar kırpılır.
  static Future<List<Offset>?> detectQuadFromY(
    Uint8List y,
    int width,
    int height,
    int rowStride,
  ) async {
    cv.Mat? gray;
    cv.Mat? small;
    try {
      final Uint8List data;
      if (rowStride == width) {
        data = y.length == width * height
            ? y
            : Uint8List.sublistView(y, 0, width * height);
      } else {
        data = Uint8List(width * height);
        for (var r = 0; r < height; r++) {
          data.setRange(r * width, (r + 1) * width, y, r * rowStride);
        }
      }
      gray = cv.Mat.fromList(height, width, cv.MatType.CV_8UC1, data);

      // Canlı akış için en uzun kenar 480.
      final longest = width > height ? width : height;
      final scale = longest > 480 ? 480 / longest : 1.0;
      final w = (width * scale).round();
      final h = (height * scale).round();
      small = scale < 1.0
          ? await cv.resizeAsync(gray, (w, h), interpolation: cv.INTER_AREA)
          : gray;

      return await _findQuad(small, w, h);
    } finally {
      if (small != null && !identical(small, gray)) small.dispose();
      gray?.dispose();
    }
  }

  /// Ortak boru hattı (iki giriş de burayı kullanır). [gray] küçültülmüş gri
  /// görüntü, [w]×[h] boyutunda. Normalize ve sıralı köşe döner; yoksa null.
  /// Sırayla üç Canny eşik çifti denenir.
  static Future<List<Offset>?> _findQuad(cv.Mat gray, int w, int h) async {
    cv.Mat? blurred;
    cv.Mat? kernel;
    try {
      // Küçük (canlı) görüntüde çekirdekler de küçük olmalı.
      final big = (w > h ? w : h) >= 600;
      final bk = big ? 7 : 5;
      final ck = big ? 5 : 3;
      blurred = await cv.gaussianBlurAsync(gray, (bk, bk), 0);
      kernel = cv.getStructuringElement(cv.MORPH_RECT, (ck, ck));

      // Not: Mat.data bu paket sürümünde çalışmıyor (cv_Mat_total yok), medyan
      // yerine sabit eşik çiftleri sırayla denenir.
      const configs = <(double, double)>[
        (50.0, 150.0),
        (25.0, 75.0),
        (100.0, 250.0),
      ];
      final minArea = 0.12 * w * h;
      final pixels = Uint8List.fromList(
        blurred.dataPtr.cast<ffi.Uint8>().asTypedList(w * h),
      );

      for (final (t1, t2) in configs) {
        cv.Mat? edges;
        cv.Mat? closed;
        try {
          edges = await cv.cannyAsync(blurred, t1, t2);
          try {
            closed = await cv.morphologyExAsync(edges, cv.MORPH_CLOSE, kernel);
          } on ArgumentError {
            // Yerel işlev yoksa (paket sürümü) eski yönteme dön.
            closed = await cv.dilateAsync(edges, kernel);
          }

          final (contours, _) = await cv.findContoursAsync(
            closed,
            cv.RETR_LIST,
            cv.CHAIN_APPROX_SIMPLE,
          );

          // Alana göre sırala, ilk 5.
          final scored = <(cv.VecPoint, double)>[];
          for (final c in contours) {
            scored.add((c, _polyArea(c)));
          }
          scored.sort((a, b) => b.$2.compareTo(a.$2));

          List<Offset>? best;
          var bestTouch = 99;
          for (final (contour, _) in scored.take(5)) {
            final cand = await _quadFromContour(contour, minArea);
            if (cand == null ||
                !looksLikePaper(
                  pixels,
                  w,
                  h,
                  _order(cand),
                  darkerInside: true,
                )) {
              continue;
            }
            final tc = _borderTouches(cand, w, h);
            if (tc < bestTouch) {
              best = cand;
              bestTouch = tc;
            }
            if (tc == 0) break;
          }
          if (best != null) {
            final q = best;
            // Sıralama piksel koordinatında, sonra normalize.
            return [for (final o in _order(q)) Offset(o.dx / w, o.dy / h)];
          }
        } finally {
          edges?.dispose();
          closed?.dispose();
        }
      }
      return null;
    } finally {
      blurred?.dispose();
      kernel?.dispose();
    }
  }

  /// Konturdan dört köşeli, dışbükey, yeterince büyük çokgen arar (piksel).
  /// Önce epsilon 0.02–0.05 denenir; olmazsa konturun dışbükey zarfında tekrar.
  static Future<List<Offset>?> _quadFromContour(
    cv.VecPoint contour,
    double minArea,
  ) async {
    const eps = [0.02, 0.03, 0.04, 0.05];

    final peri = await cv.arcLengthAsync(contour, true);
    for (final k in eps) {
      final q = await _tryApprox(contour, k * peri, minArea);
      if (q != null) return q;
    }

    final hull = _hull([for (final p in contour) (p.x, p.y)]);
    if (hull.length < 4) return null;
    final hv = cv.VecPoint.fromList([
      for (final p in hull) cv.Point(p.$1, p.$2),
    ]);
    final hPeri = await cv.arcLengthAsync(hv, true);
    for (final k in eps) {
      final q = await _tryApprox(hv, k * hPeri, minArea);
      if (q != null) return q;
    }
    return null;
  }

  static Future<List<Offset>?> _tryApprox(
    cv.VecPoint contour,
    double epsilon,
    double minArea,
  ) async {
    final approx = await cv.approxPolyDPAsync(contour, epsilon, true);
    if (approx.length != 4) return null;
    if (!cv.isContourConvex(approx)) return null;
    final area = await cv.contourAreaAsync(approx);
    if (area < minArea) return null;
    return [for (final pt in approx) Offset(pt.x.toDouble(), pt.y.toDouble())];
  }

  /// Kontur alani (shoelace, saf Dart; native cagri yok).
  static double _polyArea(cv.VecPoint c) {
    var s = 0.0;
    int? fx, fy, px, py;
    for (final p in c) {
      if (fx == null) {
        fx = p.x;
        fy = p.y;
      } else {
        s += px! * p.y - p.x * py!;
      }
      px = p.x;
      py = p.y;
    }
    if (fx != null && px != null) s += px * fy! - fx * py!;
    return s.abs() / 2;
  }

  /// Kac kose goruntu kenarina yapisik (piksel, 2 px tolerans).
  static int _borderTouches(List<Offset> q, int w, int h) {
    var n = 0;
    for (final o in q) {
      if (o.dx <= 2 || o.dx >= w - 3 || o.dy <= 2 || o.dy >= h - 3) n++;
    }
    return n;
  }

  /// Dışbükey zarf (monotone chain).
  static List<(int, int)> _hull(List<(int, int)> pts) {
    final p = [...pts]
      ..sort(
        (a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2),
      );
    if (p.length < 3) return p;
    int cross((int, int) o, (int, int) a, (int, int) b) =>
        (a.$1 - o.$1) * (b.$2 - o.$2) - (a.$2 - o.$2) * (b.$1 - o.$1);

    final lower = <(int, int)>[];
    for (final q in p) {
      while (lower.length >= 2 &&
          cross(lower[lower.length - 2], lower.last, q) <= 0) {
        lower.removeLast();
      }
      lower.add(q);
    }
    final upper = <(int, int)>[];
    for (final q in p.reversed) {
      while (upper.length >= 2 &&
          cross(upper[upper.length - 2], upper.last, q) <= 0) {
        upper.removeLast();
      }
      upper.add(q);
    }
    lower.removeLast();
    upper.removeLast();
    return [...lower, ...upper];
  }

  /// Normalize köşelerle perspektifi düzeltir, JPEG (kalite 90) olarak [outPath]'e yazar.
  /// Köşe sırası: sol-üst, sağ-üst, sağ-alt, sol-alt. En uzun kenar ≤ 3508.
  /// [turns]: sonucun saat yönünde çeyrek tur sayısı.
  static Future<String> warp(
    String imagePath,
    List<Offset> corners,
    String outPath, {
    int turns = 0,
  }) async {
    cv.Mat? src;
    cv.Mat? matrix;
    cv.Mat? dst;
    cv.VecPoint2f? from;
    cv.VecPoint2f? to;
    cv.VecI32? params;
    try {
      src = await cv.imreadAsync(imagePath);
      if (src.isEmpty) throw Exception('Görüntü okunamadı: $imagePath');

      final w = src.cols.toDouble();
      final h = src.rows.toDouble();
      // Döndürme: çıktının sol-üst köşesi olarak bir önceki köşeden başla.
      final p = [
        for (var i = 0; i < 4; i++)
          Offset(
            corners[(i - turns) % 4].dx * w,
            corners[(i - turns) % 4].dy * h,
          ),
      ];

      double outW = math.max((p[0] - p[1]).distance, (p[3] - p[2]).distance);
      double outH = math.max((p[0] - p[3]).distance, (p[1] - p[2]).distance);
      final longest = math.max(outW, outH);
      if (longest > 3508) {
        final s = 3508 / longest;
        outW *= s;
        outH *= s;
      }
      final ow = math.max(1, outW.round());
      final oh = math.max(1, outH.round());

      from = cv.VecPoint2f.fromList([
        for (final o in p) cv.Point2f(o.dx, o.dy),
      ]);
      to = cv.VecPoint2f.fromList([
        cv.Point2f(0, 0),
        cv.Point2f(ow - 1.0, 0),
        cv.Point2f(ow - 1.0, oh - 1.0),
        cv.Point2f(0, oh - 1.0),
      ]);

      matrix = await cv.getPerspectiveTransform2fAsync(from, to);
      dst = await cv.warpPerspectiveAsync(src, matrix, (ow, oh));
      params = cv.VecI32.fromList([cv.IMWRITE_JPEG_QUALITY, 90]);
      final ok = await cv.imwriteAsync(outPath, dst, params: params);
      if (!ok) throw Exception('Görüntü yazılamadı: $outPath');
      return outPath;
    } finally {
      src?.dispose();
      matrix?.dispose();
      dst?.dispose();
      from?.dispose();
      to?.dispose();
      params?.dispose();
    }
  }

  /// Görüntünün gri pikselleri, en uzun kenar ≤ [longest].
  static Future<({Uint8List bytes, int width, int height})> luma(
    String imagePath,
    int longest,
  ) async {
    cv.Mat? src;
    cv.Mat? gray;
    cv.Mat? small;
    try {
      src = await cv.imreadAsync(imagePath);
      if (src.isEmpty) throw Exception('Görüntü okunamadı: $imagePath');
      gray = await cv.cvtColorAsync(src, cv.COLOR_BGR2GRAY);
      final s = longest / math.max(src.cols, src.rows);
      if (s < 1) {
        small = await cv.resizeAsync(gray, (
          math.max(1, (src.cols * s).round()),
          math.max(1, (src.rows * s).round()),
        ), interpolation: cv.INTER_AREA);
      }
      final out = small ?? gray;
      return (
        bytes: Uint8List.fromList(
          out.dataPtr.cast<ffi.Uint8>().asTypedList(out.rows * out.cols),
        ),
        width: out.cols,
        height: out.rows,
      );
    } finally {
      src?.dispose();
      gray?.dispose();
      small?.dispose();
    }
  }

  /// Canlı akışta bulunan köşeleri fotoğrafa taşır. İkisi de aynı sensörün
  /// ortasından kırpılmıştır, yalnız en/boy oranları farklı olabilir
  /// ([streamRatio], [photoRatio]: kısa kenar / uzun kenar, dik görüntü).
  static List<Offset> liveToPhoto(
    List<Offset> quad,
    double streamRatio,
    double photoRatio,
  ) {
    final sx = math.min(1.0, streamRatio / photoRatio);
    final sy = math.min(1.0, photoRatio / streamRatio);
    return [
      for (final o in quad)
        Offset(
          (0.5 + (o.dx - 0.5) * sx).clamp(0.0, 1.0),
          (0.5 + (o.dy - 0.5) * sy).clamp(0.0, 1.0),
        ),
    ];
  }

  /// Kırpılmış görüntüye filtre + kontrast uygular, JPEG (kalite 90) bayt döner.
  static Future<Uint8List> applyFilter(
    String croppedPath,
    EditFilter f,
    double contrast, {
    bool removeShadow = false,
  }) async {
    final mats = <cv.Mat>[];
    cv.CLAHE? clahe;
    cv.VecMat? channels;
    cv.VecMat? toMerge;
    cv.VecI32? params;
    try {
      final src = await cv.imreadAsync(croppedPath);
      mats.add(src);
      if (src.isEmpty) throw Exception('Görüntü okunamadı: $croppedPath');
      var cur = src;
      if (removeShadow) {
        cur = await _normalizeIllumination(cur, mats);
      }

      switch (f) {
        case EditFilter.original:
          break;
        case EditFilter.enhance:
          final lab = await cv.cvtColorAsync(cur, cv.COLOR_BGR2Lab);
          mats.add(lab);
          channels = await cv.splitAsync(lab);
          clahe = cv.createCLAHE(clipLimit: 2.0, tileGridSize: (8, 8));
          final l2 = await clahe.applyAsync(channels[0]);
          mats.add(l2);
          toMerge = cv.VecMat.fromList([l2, channels[1], channels[2]]);
          final merged = await cv.mergeAsync(toMerge);
          mats.add(merged);
          cur = await cv.cvtColorAsync(merged, cv.COLOR_Lab2BGR);
          mats.add(cur);
        case EditFilter.gray:
          cur = await cv.cvtColorAsync(cur, cv.COLOR_BGR2GRAY);
          mats.add(cur);
        case EditFilter.bw:
          final gray = await cv.cvtColorAsync(cur, cv.COLOR_BGR2GRAY);
          mats.add(gray);
          cur = await cv.adaptiveThresholdAsync(
            gray,
            255,
            cv.ADAPTIVE_THRESH_GAUSSIAN_C,
            cv.THRESH_BINARY,
            35,
            15,
          );
          mats.add(cur);
      }

      if ((contrast - 1.0).abs() > 0.001) {
        cur = await cv.convertScaleAbsAsync(cur, alpha: contrast, beta: 0);
        mats.add(cur);
      }

      params = cv.VecI32.fromList([cv.IMWRITE_JPEG_QUALITY, 90]);
      final (ok, bytes) = await cv.imencodeAsync('.jpg', cur, params: params);
      if (!ok) throw Exception('Görüntü kodlanamadı');
      return bytes;
    } finally {
      for (final m in mats) {
        m.dispose();
      }
      clahe?.dispose();
      channels?.dispose();
      toMerge?.dispose();
      params?.dispose();
    }
  }

  /// Gölgeli aydınlatmayı düzeltir: küçük çözünürlükte arka plan haritası
  /// (kanal başına closing: dilate 15×15 sonra erode 15×15) çıkarılır, [src] ona
  /// bölünür. [src] BGR 3 kanal; sonuç [src] ile aynı boyutta. Oluşturulan her Mat
  /// [mats]'e eklenir, çağıran dispose eder ([src] hariç).
  ///
  /// Bu paket derlemesinde `divide`, `erode`, `medianBlur` yok (yalnız `dilate`,
  /// `GaussianBlur`, `convertScaleAbs`, `resize`, `split`, `merge`...): erode =
  /// ters çevir → dilate → ters çevir; bölme `Mat.dataPtr` üzerinden isolate'te
  /// 256×256 tablo ile yapılır (`Mat.data` çalışmıyor, `dataPtr` çalışıyor).
  static Future<cv.Mat> _normalizeIllumination(
    cv.Mat src,
    List<cv.Mat> mats,
  ) async {
    cv.Mat? kernel;
    cv.VecMat? channels;
    cv.VecMat? bgChannels;
    try {
      if (src.channels != 3) throw Exception('BGR 3 kanal bekleniyordu');
      final longest = math.max(src.cols, src.rows);
      var small = src;
      if (longest > 600) {
        final s = 600 / longest;
        small = await cv.resizeAsync(src, (
          math.max(1, (src.cols * s).round()),
          math.max(1, (src.rows * s).round()),
        ), interpolation: cv.INTER_AREA);
        mats.add(small);
      }

      channels = await cv.splitAsync(small);
      kernel = cv.getStructuringElement(cv.MORPH_RECT, (15, 15));
      final bgList = <cv.Mat>[];
      for (var i = 0; i < 3; i++) {
        final d = await cv.dilateAsync(channels[i], kernel);
        mats.add(d);
        final inv1 = await cv.convertScaleAbsAsync(d, alpha: -1, beta: 255);
        mats.add(inv1);
        final dInv = await cv.dilateAsync(inv1, kernel);
        mats.add(dInv);
        final closed = await cv.convertScaleAbsAsync(
          dInv,
          alpha: -1,
          beta: 255,
        );
        mats.add(closed);
        bgList.add(closed);
      }
      bgChannels = cv.VecMat.fromList(bgList);
      final bgSmall = await cv.mergeAsync(bgChannels);
      mats.add(bgSmall);
      final bg = await cv.resizeAsync(bgSmall, (
        src.cols,
        src.rows,
      ), interpolation: cv.INTER_LINEAR);
      mats.add(bg);
      if (bg.rows != src.rows || bg.cols != src.cols || bg.channels != 3) {
        throw Exception('Arka plan boyutu uyuşmuyor');
      }

      // sonuç = min(255, src * 255 / bg), bg'nin tamponuna yazılır.
      final n = src.rows * src.cols * 3;
      final srcAddr = src.dataPtr.address;
      final bgAddr = bg.dataPtr.address;
      await Isolate.run(() {
        final tbl = Uint8List(65536);
        for (var s = 0; s < 256; s++) {
          for (var b = 0; b < 256; b++) {
            tbl[(s << 8) | b] = b == 0
                ? 255
                : math.min(255, (s * 255 + (b >> 1)) ~/ b);
          }
        }
        final sv = ffi.Pointer<ffi.Uint8>.fromAddress(srcAddr).asTypedList(n);
        final bv = ffi.Pointer<ffi.Uint8>.fromAddress(bgAddr).asTypedList(n);
        for (var i = 0; i < n; i++) {
          bv[i] = tbl[(sv[i] << 8) | bv[i]];
        }
      });
      return bg;
    } finally {
      kernel?.dispose();
      channels?.dispose();
      bgChannels?.dispose();
    }
  }

  /// Sıra: sol-üst, sağ-üst, sağ-alt, sol-alt. Ağırlık merkezine göre açıyla
  /// sıralar (eğik belgede iki köşenin aynı noktaya düşmesini önler).
  static List<Offset> _order(List<Offset> p) {
    final cx = p.fold<double>(0, (s, o) => s + o.dx) / p.length;
    final cy = p.fold<double>(0, (s, o) => s + o.dy) / p.length;
    final s = [...p]
      ..sort(
        (a, b) => math
            .atan2(a.dy - cy, a.dx - cx)
            .compareTo(math.atan2(b.dy - cy, b.dx - cx)),
      );
    // y aşağı olduğundan artan açı ekranda saat yönüdür: sol-üst, sağ-üst, sağ-alt, sol-alt.
    var start = 0;
    for (var i = 1; i < s.length; i++) {
      if (s[i].dx + s[i].dy < s[start].dx + s[start].dy) start = i;
    }
    return [for (var i = 0; i < s.length; i++) s[(start + i) % s.length]];
  }
}
