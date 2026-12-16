import 'dart:io';
import 'dart:ui' show Offset, Size;

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../data/models.dart';
import '../services.dart';

enum EditFilter { original, enhance, gray, bw }

/// Kimlik Kartı modunda sıradaki çekim: ön yüz, arka yüz, bitti.
enum IdStep { front, back, done }

class Stroke {
  int color;
  double width; // görüntü genişliğine normalize
  List<Offset> points; // görüntü boyutuna normalize

  Stroke({required this.color, required this.width, List<Offset>? points})
      : points = points ?? [];
}

/// Sayfaya yerleştirilmiş imza. [cx]/[cy] imza merkezi, görüntü boyutuna
/// normalize (0–1); [width] görüntü genişliğine oranlı (0.05–1.0).
/// Yükseklik PNG en-boy oranından gelir.
class SignaturePlacement {
  String imagePath;
  double cx;
  double cy;
  double width;

  /// Saat yönünde çeyrek tur sayısı (0–3); sayfa döndürülünce artar.
  int turns;

  SignaturePlacement({
    required this.imagePath,
    this.cx = 0.5,
    this.cy = 0.5,
    this.width = 0.35,
    this.turns = 0,
  });

  SignaturePlacement copy() => SignaturePlacement(
        imagePath: imagePath,
        cx: cx,
        cy: cy,
        width: width,
        turns: turns,
      );
}

/// Sayfa saat yönünde 90° dönünce çizim ve imzaların yeni yerleri.
/// `oldSize` sayfanın dönmeden önceki piksel boyutu.
class PageRotation {
  PageRotation._();

  static List<Stroke> strokes(List<Stroke> items, Size oldSize) => [
        for (final s in items)
          Stroke(
            color: s.color,
            width: s.width * oldSize.width / oldSize.height,
            points: [for (final p in s.points) Offset(1 - p.dy, p.dx)],
          ),
      ];

  static List<SignaturePlacement> signatures(
    List<SignaturePlacement> items,
    Size oldSize,
  ) =>
      [
        for (final s in items)
          SignaturePlacement(
            imagePath: s.imagePath,
            cx: 1 - s.cy,
            cy: s.cx,
            width: s.width * oldSize.width / oldSize.height,
            turns: (s.turns + 1) % 4,
          ),
      ];
}

class EditState {
  EditFilter filter = EditFilter.original;
  double contrast = 1.0;
  bool removeShadow = false;
  String watermark = '';
  double watermarkOpacity = 0.4;
  List<Stroke> strokes = [];
  List<SignaturePlacement> signatures = [];
}

class PageDraft {
  final String id;
  final String rawPath;
  List<Offset>? corners; // normalize 0–1: sol-üst, sağ-üst, sağ-alt, sol-alt
  String? croppedPath;

  /// Saat yönünde çeyrek tur sayısı (0–3). Yeniden kırpınca korunur.
  int turns = 0;
  String? editedPath;
  EditState edit = EditState();

  PageDraft({required this.id, required this.rawPath});

  String get finalPath => editedPath ?? croppedPath ?? rawPath;
}

class ScanSession extends ChangeNotifier {
  ScanSession._();
  static final ScanSession instance = ScanSession._();

  final List<PageDraft> pages = [];
  ScanMode _mode = ScanMode.document;

  /// Doluysa taranan sayfalar yeni belge yerine bu belgenin sonuna eklenir.
  String? appendToScanId;

  ScanMode get mode => _mode;
  set mode(ScanMode value) {
    if (_mode == value) return;
    _mode = value;
    _idStep = IdStep.front;
    notifyListeners();
  }

  IdStep _idStep = IdStep.front;

  /// Kimlik Kartı modunda sıradaki adım. `done` değilken
  /// `pages.length == idStep.index` olmalıdır.
  IdStep get idStep => _idStep;
  set idStep(IdStep value) {
    if (_idStep == value) return;
    _idStep = value;
    notifyListeners();
  }

  /// Tüm sayfaları tek bir sayfayla değiştirir (kimlik birleşik sayfası).
  void replaceAllWith(PageDraft page) {
    pages
      ..clear()
      ..add(page);
    notifyListeners();
  }

  /// Sayfayı ekler, indeksini döner.
  int addPage(String rawPath) {
    pages.add(PageDraft(id: const Uuid().v4(), rawPath: rawPath));
    notifyListeners();
    return pages.length - 1;
  }

  /// Kırpılmış hâliyle hazır sayfayı ekler.
  void addCropped(PageDraft page) {
    pages.add(page);
    notifyListeners();
  }

  /// Sayfa görüntüsü değişince listeleri (küçük resimler) yeniler.
  void pageChanged() => notifyListeners();

  void removeAt(int index) {
    pages.removeAt(index);
    notifyListeners();
  }

  void move(int from, int to) {
    final page = pages.removeAt(from);
    pages.insert(to, page);
    notifyListeners();
  }

  /// Oturumu sıfırlar ve oturum klasörünü siler.
  Future<void> clear() async {
    pages.clear();
    appendToScanId = null;
    _mode = ScanMode.document;
    _idStep = IdStep.front;
    notifyListeners();
    final Directory dir = await Services.files.sessionDir();
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }
}
