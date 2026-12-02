import 'package:material_ui/material_ui.dart';
import 'package:paperless/ui/library/library_screen.dart';
import 'package:paperless/ui/scan/scan_screen.dart';
import 'package:paperless/ui/settings/settings_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  void _openScan() {
    Navigator.of(context).push(
      MaterialPageRoute(
        settings: const RouteSettings(name: 'scan'),
        builder: (_) => const ScanScreen(),
      ),
    );
  }

  Widget _navItem({
    required IconData icon,
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    final cs = Theme.of(context).colorScheme;
    final color = active ? cs.primary : cs.onSurfaceVariant;
    return InkWell(
      customBorder: const StadiumBorder(),
      onTap: onTap,
      child: SizedBox(
        width: 72,
        height: 52,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 24, color: color),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _bottomBar() {
    final cs = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: cs.surface,
        boxShadow: const [
          BoxShadow(
            color: Color(0x0A191C1D),
            blurRadius: 16,
            offset: Offset(0, -2),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 64,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _navItem(
                icon: Icons.home,
                label: 'Ana Ekran',
                active: _index == 0,
                onTap: () => setState(() => _index = 0),
              ),
              Transform.translate(
                offset: const Offset(0, -12),
                child: Material(
                  color: cs.primaryContainer,
                  shape: const CircleBorder(),
                  elevation: 6,
                  shadowColor: cs.primaryContainer,
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: _openScan,
                    child: SizedBox(
                      width: 56,
                      height: 56,
                      child: Icon(
                        Icons.document_scanner,
                        size: 28,
                        color: cs.onPrimaryContainer,
                      ),
                    ),
                  ),
                ),
              ),
              _navItem(
                icon: Icons.settings,
                label: 'Ayarlar',
                active: _index == 1,
                onTap: () => setState(() => _index = 1),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _index == 0,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) setState(() => _index = 0);
      },
      child: Scaffold(
        body: IndexedStack(
          index: _index,
          children: [
            LibraryScreen(onOpenSettings: () => setState(() => _index = 1)),
            const SettingsScreen(),
          ],
        ),
        bottomNavigationBar: _bottomBar(),
      ),
    );
  }
}
