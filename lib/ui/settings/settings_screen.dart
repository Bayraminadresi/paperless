import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:paperless/data/apk_service.dart';
import 'package:paperless/scan/session.dart';
import 'package:paperless/services.dart';
import 'package:paperless/ui/onboarding/onboarding_screen.dart';
import 'package:paperless/ui/signature/signatures_screen.dart';
import 'package:paperless/ui/widgets/quick_logo.dart';
import 'package:share_plus/share_plus.dart';

/// Ayarlar ekranı. Tasarım: settings.html (bölümlü, yuvarlak kartlı liste).
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  String _format = 'PDF';
  bool _loaded = false;
  bool _clearing = false;
  bool _sharing = false;
  String? _version;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final s = Services.settings;
    final format = await s.get('default_format', 'PDF');
    String? version;
    try {
      version = await ApkService.getVersionName();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _format = format == 'JPG' ? 'JPG' : 'PDF';
      _version = version;
      _loaded = true;
    });
  }

  Future<void> _setFormat(String value) async {
    setState(() => _format = value);
    await Services.settings.set('default_format', value);
  }

  Future<void> _clearCache() async {
    setState(() => _clearing = true);
    var ok = true;
    try {
      await ScanSession.instance.clear();
      final tmp = await getTemporaryDirectory();
      if (await tmp.exists()) {
        await for (final e in tmp.list()) {
          try {
            await e.delete(recursive: true);
          } catch (_) {
            // Kullanımdaki dosya olabilir; atla.
          }
        }
      }
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    setState(() => _clearing = false);
    _snack(ok ? 'Önbellek temizlendi' : 'Önbellek temizlenemedi');
  }

  /// Store builds link to the store page and never hand out an APK.
  static const _storeBuild = bool.fromEnvironment('STORE');

  static const _downloadUrl = _storeBuild
      ? 'https://galaxystore.samsung.com/detail/io.github.bayraminadresi.paperless'
      : 'https://github.com/Bayraminadresi/paperless/releases/latest';

  /// İki yol: indirme bağlantısı (metin) ya da kurulum dosyasının kendisi
  /// (internetsiz: Quick Share, Bluetooth). Quiet Keys'teki pencerenin aynısı.
  Future<void> _shareApp() async {
    final choice = _storeBuild
        ? 0
        : await showModalBottomSheet<int>(
            context: context,
            showDragHandle: true,
            builder: (c) => SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    leading: const Icon(Icons.link),
                    title: const Text('İndirme bağlantısını paylaş'),
                    subtitle: const Text("GitHub'daki son sürüm"),
                    onTap: () => Navigator.pop(c, 0),
                  ),
                  ListTile(
                    leading: const Icon(Icons.android),
                    title: const Text('Uygulama dosyasını (APK) gönder'),
                    subtitle: const Text(
                      'İnternetsiz çalışır: Quick Share, Bluetooth',
                    ),
                    onTap: () => Navigator.pop(c, 1),
                  ),
                ],
              ),
            ),
          );
    if (choice == null || !mounted) return;
    if (choice == 0) {
      try {
        await SharePlus.instance.share(
          ShareParams(
            text:
                'Paperless: belgeleri telefonla tara, düzenle, PDF yap. '
                'İnternet istemez, her şey telefonda kalır. $_downloadUrl',
          ),
        );
      } catch (_) {
        if (mounted) _snack('Paylaşılamadı');
      }
      return;
    }
    setState(() => _sharing = true);
    try {
      final path = await ApkService.copyToCache();
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile(path, mimeType: 'application/vnd.android.package-archive'),
          ],
        ),
      );
    } catch (_) {
      if (mounted) _snack('Uygulama paylaşılamadı');
    }
    if (!mounted) return;
    setState(() => _sharing = false);
  }

  void _snack(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        backgroundColor: cs.surface,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        centerTitle: true,
        automaticallyImplyLeading: false,
        toolbarHeight: 64,
        leadingWidth: 24 + 36 + 8,
        leading: const Padding(
          padding: EdgeInsets.only(left: 24),
          child: Align(alignment: Alignment.centerLeft, child: QuickLogo()),
        ),
        title: Text(
          'Ayarlar',
          style: TextStyle(
            fontSize: 18,
            height: 24 / 18,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.2,
            color: cs.onSurface,
          ),
        ),
      ),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 48),
              children: [
                _Section(
                  title: 'Tarama',
                  children: [
                    _SettingTile(
                      icon: Icons.description_outlined,
                      title: 'Varsayılan format',
                      subtitle: 'Kaydederken ilk seçilen format',
                      trailing: SegmentedButton<String>(
                        showSelectedIcon: false,
                        style: const ButtonStyle(
                          visualDensity: VisualDensity.compact,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        segments: const [
                          ButtonSegment(value: 'PDF', label: Text('PDF')),
                          ButtonSegment(value: 'JPG', label: Text('JPG')),
                        ],
                        selected: {_format},
                        onSelectionChanged: (s) => _setFormat(s.first),
                      ),
                    ),
                  ],
                ),
                _Section(
                  title: 'İmza',
                  children: [
                    _SettingTile(
                      icon: Icons.draw,
                      title: 'İmzalarım',
                      subtitle: 'Belgelere ekleyeceğin imzalar',
                      trailing: Icon(
                        Icons.chevron_right,
                        color: cs.onSurfaceVariant,
                      ),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const SignaturesScreen(),
                        ),
                      ),
                    ),
                  ],
                ),
                _Section(
                  title: 'Depolama',
                  children: [
                    _SettingTile(
                      icon: Icons.share_outlined,
                      title: 'Uygulamayı paylaş',
                      subtitle: _storeBuild
                          ? 'İndirme bağlantısını gönder'
                          : 'Bağlantı ya da kurulum dosyası (APK)',
                      trailing: _sharing
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Icon(
                              Icons.chevron_right,
                              color: cs.onSurfaceVariant,
                            ),
                      onTap: _sharing ? null : _shareApp,
                    ),
                    _SettingTile(
                      icon: Icons.cleaning_services_outlined,
                      title: 'Önbelleği temizle',
                      subtitle: 'Oturum ve geçici dosyalar silinir',
                      trailing: _clearing
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : null,
                      onTap: _clearing ? null : _clearCache,
                    ),
                  ],
                ),
                _Section(
                  title: 'Yardım',
                  children: [
                    _SettingTile(
                      icon: Icons.help_outline,
                      title: 'Tanıtımı tekrar göster',
                      trailing: Icon(
                        Icons.chevron_right,
                        color: cs.onSurfaceVariant,
                      ),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const OnboardingScreen(replay: true),
                        ),
                      ),
                    ),
                  ],
                ),
                if (_version != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 32),
                    child: Text(
                      'Paperless $_version',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        height: 16 / 12,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

/// Bölüm başlığı + yuvarlatılmış kart; satırlar arasına ince ayraç koyar.
class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final items = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) {
        items.add(
          Container(
            height: 1,
            margin: const EdgeInsets.symmetric(horizontal: 16),
            color: cs.outlineVariant.withValues(alpha: 0.5),
          ),
        );
      }
      items.add(children[i]);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 24, 4, 8),
          child: Text(
            title,
            style: TextStyle(
              fontSize: 13,
              height: 18 / 13,
              fontWeight: FontWeight.w600,
              color: cs.onSurfaceVariant,
            ),
          ),
        ),
        Material(
          color: cs.surfaceContainerLow,
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: Column(children: items),
        ),
      ],
    );
  }
}

/// İkon kutusu + başlık/alt başlık + isteğe bağlı sağ widget.
class _SettingTile extends StatelessWidget {
  const _SettingTile({
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: cs.primaryFixed,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, size: 22, color: cs.onPrimaryFixedVariant),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 15,
                        height: 20 / 15,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface,
                      ),
                    ),
                    if (subtitle != null)
                      Text(
                        subtitle!,
                        style: TextStyle(
                          fontSize: 12,
                          height: 16 / 12,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 16), trailing!],
            ],
          ),
        ),
      ),
    );
  }
}
