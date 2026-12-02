enum ScanMode {
  document('Belge', 'Belge'),
  card('Kartvizit', 'Kartvizit'),
  whiteboard('Beyaz Tahta', 'Tahta'),
  receipt('Fiş', 'Fiş'),
  idCard('Kimlik Kartı', 'Kimlik');

  const ScanMode(this.label, this.prefix);

  final String label;
  final String prefix;

  static ScanMode fromName(String? name) {
    return ScanMode.values.firstWhere(
      (m) => m.name == name,
      orElse: () => ScanMode.document,
    );
  }
}

class FolderRec {
  final String id;
  final String name;
  final int createdAt;
  final int updatedAt;
  final int? deletedAt;

  const FolderRec({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
  });

  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'createdAt': createdAt,
        'updatedAt': updatedAt,
        'deletedAt': deletedAt,
      };

  factory FolderRec.fromMap(Map<String, Object?> m) => FolderRec(
        id: m['id'] as String,
        name: m['name'] as String,
        createdAt: (m['createdAt'] as int?) ?? 0,
        updatedAt: (m['updatedAt'] as int?) ?? 0,
        deletedAt: m['deletedAt'] as int?,
      );
}

class ScanRec {
  final String id;
  final String title;
  final String format; // 'PDF' | 'JPG'
  final ScanMode mode;
  final String? folderId;
  final int pageCount;
  final String? coverPath;
  final String? ocrText;
  final int createdAt;
  final int updatedAt;
  final int? deletedAt;

  const ScanRec({
    required this.id,
    required this.title,
    required this.format,
    required this.mode,
    this.folderId,
    required this.pageCount,
    this.coverPath,
    this.ocrText,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
  });

  Map<String, Object?> toMap() => {
        'id': id,
        'title': title,
        'format': format,
        'mode': mode.name,
        'folderId': folderId,
        'pageCount': pageCount,
        'coverPath': coverPath,
        'ocrText': ocrText,
        'createdAt': createdAt,
        'updatedAt': updatedAt,
        'deletedAt': deletedAt,
      };

  factory ScanRec.fromMap(Map<String, Object?> m) => ScanRec(
        id: m['id'] as String,
        title: (m['title'] as String?) ?? '',
        format: (m['format'] as String?) ?? 'PDF',
        mode: ScanMode.fromName(m['mode'] as String?),
        folderId: m['folderId'] as String?,
        pageCount: (m['pageCount'] as int?) ?? 0,
        coverPath: m['coverPath'] as String?,
        ocrText: m['ocrText'] as String?,
        createdAt: (m['createdAt'] as int?) ?? 0,
        updatedAt: (m['updatedAt'] as int?) ?? 0,
        deletedAt: m['deletedAt'] as int?,
      );
}

class PageRec {
  final String id;
  final String scanId;
  final int pageIndex;
  final String imagePath;

  const PageRec({
    required this.id,
    required this.scanId,
    required this.pageIndex,
    required this.imagePath,
  });

  Map<String, Object?> toMap() => {
        'id': id,
        'scanId': scanId,
        'pageIndex': pageIndex,
        'imagePath': imagePath,
      };

  factory PageRec.fromMap(Map<String, Object?> m) => PageRec(
        id: m['id'] as String,
        scanId: m['scanId'] as String,
        pageIndex: (m['pageIndex'] as int?) ?? 0,
        imagePath: m['imagePath'] as String,
      );
}

class SignatureRec {
  final String id;
  final String imagePath;
  final int createdAt;

  const SignatureRec({
    required this.id,
    required this.imagePath,
    required this.createdAt,
  });

  Map<String, Object?> toMap() => {
        'id': id,
        'imagePath': imagePath,
        'createdAt': createdAt,
      };

  factory SignatureRec.fromMap(Map<String, Object?> m) => SignatureRec(
        id: m['id'] as String,
        imagePath: m['imagePath'] as String,
        createdAt: (m['createdAt'] as int?) ?? 0,
      );
}
