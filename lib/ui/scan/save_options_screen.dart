import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:paperless/data/document_files.dart';
import 'package:paperless/data/models.dart';
import 'package:paperless/scan/session.dart';
import 'package:paperless/services.dart';
import 'package:paperless/ui/widgets/new_folder_dialog.dart';
import 'package:uuid/uuid.dart';

const _noFolder = '__none__';
const _newFolder = '__new__';

class SaveOptionsScreen extends StatefulWidget {
  const SaveOptionsScreen({super.key});

  @override
  State<SaveOptionsScreen> createState() => _SaveOptionsScreenState();
}

class _SaveOptionsScreenState extends State<SaveOptionsScreen> {
  final _nameController = TextEditingController();
  String _format = 'PDF';
  bool _saving = false;
  String _progress = '';
  bool _runOcr = true;
  String? _error;
  List<FolderRec> _folders = [];
  String? _folderId;

  @override
  void initState() {
    super.initState();
    _nameController.text = _defaultName();
    _loadDefaultFormat();
    _loadFolders();
  }

  Future<void> _loadFolders() async {
    final folders = await Services.repo.listFolders();
    if (!mounted) return;
    setState(() => _folders = folders);
  }

  Future<void> _onFolderChanged(String? value) async {
    if (value == _newFolder) {
      final name = await showNewFolderDialog(context);
      if (name == null) return;
      final id = await Services.repo.createFolder(name);
      await _loadFolders();
      if (!mounted) return;
      setState(() => _folderId = id);
    } else {
      setState(() => _folderId = value == _noFolder ? null : value);
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  void _showProgress(int page, int total) {
    if (mounted) setState(() => _progress = 'Metin tanınıyor ($page/$total)');
  }

  String _two(int n) => n.toString().padLeft(2, '0');

  String _defaultName() {
    final now = DateTime.now();
    final date = '${now.year}-${_two(now.month)}-${_two(now.day)}';
    final time = '${_two(now.hour)}.${_two(now.minute)}';
    return '${ScanSession.instance.mode.prefix} $date $time';
  }

  Future<void> _loadDefaultFormat() async {
    final value = await Services.settings.get('default_format', 'PDF');
    final ocr = await Services.settings.get('run_ocr', 'true');
    if (!mounted) return;
    setState(() {
      _format = value == 'JPG' ? 'JPG' : 'PDF';
      _runOcr = ocr != 'false';
    });
  }

  Future<void> _save() async {
    final title = _nameController.text.trim();
    if (title.isEmpty) {
      setState(() => _error = 'Ad boş olamaz');
      return;
    }
    setState(() {
      _error = null;
      _saving = true;
    });
    final session = ScanSession.instance;
    final scanId = const Uuid().v4();
    try {
      final sources = session.pages.map((e) => e.finalPath).toList();
      final paths = await Services.files.savePages(scanId, sources);
      final ocr = await DocumentFiles.write(
        scanId: scanId,
        format: _format,
        pagePaths: paths,
        recognize: _runOcr,
        onPage: (n) => _showProgress(n, paths.length),
      );
      await Services.repo.createScan(
        id: scanId,
        title: title,
        format: _format,
        mode: session.mode,
        folderId: _folderId,
        pagePaths: paths,
        ocrText: ocr.text,
      );
      final mode = session.mode;
      await session.clear();
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).popUntil((route) => route.isFirst);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            ocr.failed
                ? 'Kaydedildi, metin tanıma başarısız'
                : 'Kaydedildi (${mode.label})',
          ),
        ),
      );
    } catch (e) {
      await Services.files.deleteScanDir(scanId);
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Kaydedilemedi: $e';
      });
    }
  }

  Future<void> _append(String scanId) async {
    setState(() {
      _error = null;
      _saving = true;
    });
    final session = ScanSession.instance;
    final newPaths = <String>[];
    try {
      final scan = await Services.repo.getScan(scanId);
      if (scan == null) throw 'Belge bulunamadı';
      final existing = await Services.repo.getPages(scanId);
      final dir = await Services.files.scanDir(scanId);
      var n = existing.length;
      for (final page in session.pages) {
        var dest = p.join(dir.path, 'page_$n.jpg');
        while (await File(dest).exists()) {
          n++;
          dest = p.join(dir.path, 'page_$n.jpg');
        }
        await File(page.finalPath).copy(dest);
        newPaths.add(dest);
        n++;
      }
      final all = [...existing.map((e) => e.imagePath), ...newPaths];
      // Belgenin metni tanınmışsa yeni sayfalarla birlikte yeniden tanınır.
      final ocr = await DocumentFiles.write(
        scanId: scanId,
        format: scan.format,
        pagePaths: all,
        recognize: scan.ocrText != null,
        onPage: (n) => _showProgress(n, all.length),
      );
      await Services.repo.replacePages(scanId, all, ocrText: ocr.text);
      await session.clear();
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      final nav = Navigator.of(context);
      nav.popUntil(ModalRoute.withName('scan'));
      nav.pop();
      messenger.showSnackBar(
        const SnackBar(content: Text('Sayfalar belgeye eklendi')),
      );
    } catch (e) {
      for (final path in newPaths) {
        final f = File(path);
        if (await f.exists()) await f.delete();
      }
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Eklenemedi: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final appendId = ScanSession.instance.appendToScanId;
    final append = appendId != null;
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
      appBar: AppBar(title: const Text('Kaydetme Seçenekleri')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: ListView(
          children: [
            if (append)
              Text(
                '${ScanSession.instance.pages.length} sayfa belgenin sonuna eklenecek.',
              )
            else ...[
            TextField(
              controller: _nameController,
              enabled: !_saving,
              decoration: InputDecoration(
                labelText: 'Ad',
                errorText: _error,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 24),
            const Text('Format'),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (final f in const ['PDF', 'JPG'])
                  ChoiceChip(
                    label: Text(f),
                    selected: _format == f,
                    onSelected: _saving ? null : (_) => setState(() => _format = f),
                  ),
              ],
            ),
            const SizedBox(height: 24),
            InputDecorator(
              decoration: const InputDecoration(
                labelText: 'Klasör',
                border: OutlineInputBorder(),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  isExpanded: true,
                  isDense: true,
                  value: _folderId ?? _noFolder,
                  items: [
                    const DropdownMenuItem(
                      value: _noFolder,
                      child: Text('Klasörsüz'),
                    ),
                    for (final f in _folders)
                      DropdownMenuItem(value: f.id, child: Text(f.name)),
                    const DropdownMenuItem(
                      value: _newFolder,
                      child: Text('Yeni klasör…'),
                    ),
                  ],
                  onChanged: _saving ? null : _onFolderChanged,
                ),
              ),
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Metni tanı (OCR)'),
              subtitle: Text(
                _format == 'PDF'
                    ? "PDF'in içinde arama ve kopyalama yapılabilir"
                    : 'Uygulamadaki aramada kullanılır',
              ),
              value: _runOcr,
              onChanged: _saving
                  ? null
                  : (v) {
                      setState(() => _runOcr = v);
                      Services.settings.set('run_ocr', v ? 'true' : 'false');
                    },
            ),
            ],
            if (append && _error != null) ...[
              const SizedBox(height: 16),
              Text(_error!, style: const TextStyle(color: Colors.red)),
            ],
            const SizedBox(height: 32),
            if (_saving)
              Column(
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(height: 12),
                  Text(_progress.isEmpty ? 'Kaydediliyor…' : _progress),
                ],
              )
            else
              FilledButton.icon(
                onPressed: appendId != null ? () => _append(appendId) : _save,
                icon: Icon(append ? Icons.playlist_add : Icons.save),
                label: Text(append ? 'Belgeye ekle' : 'Kaydet'),
              ),
          ],
        ),
      ),
    ),
    );
  }
}
