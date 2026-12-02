import 'package:material_ui/material_ui.dart';
import 'package:paperless/services.dart';
import 'package:paperless/ui/home_shell.dart';

/// İlk açılış "nasıl çalışır" turu (4 sayfa). [replay] true ise Ayarlar'dan
/// açılmıştır: bitince yalnız geri döner, `onboarding_done` değişmez.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key, this.replay = false});

  final bool replay;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _Slide {
  const _Slide(this.icon, this.title, this.text);

  final IconData icon;
  final String title;
  final String text;
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  static const List<_Slide> _slides = [
    _Slide(
      Icons.document_scanner,
      'Belgeni tara',
      'Kamerayı belgeye tut; kenarlar otomatik bulunur ve çekim kendiliğinden yapılır.',
    ),
    _Slide(
      Icons.tune,
      'Düzenle',
      'Kırp, filtre uygula, gölgeyi kaldır, filigran ve çizim ekle. OCR ile metni seçip kopyala.',
    ),
    _Slide(
      Icons.draw,
      'İmzala ve kimlik tara',
      "İmzanı Ayarlar → İmzalarım'a çiz, belgeye istediğin yere ekle. Kimlik modu ön ve arka yüzü tek sayfaya koyar.",
    ),
    _Slide(
      Icons.ios_share,
      'Kaydet ve paylaş',
      'PDF ya da JPG olarak kaydet, klasörlere ayır, ara ve paylaş. Verilerin cihazında kalır.',
    ),
  ];

  final PageController _ctl = PageController();
  int _page = 0;
  bool _finishing = false;

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  Future<void> _finish() async {
    if (_finishing) return;
    _finishing = true;
    final nav = Navigator.of(context);
    if (widget.replay) {
      nav.pop();
      return;
    }
    await Services.settings.set('onboarding_done', 'true');
    nav.pushReplacement(MaterialPageRoute(builder: (_) => const HomeShell()));
  }

  void _next() {
    if (_page >= _slides.length - 1) {
      _finish();
    } else {
      _ctl.nextPage(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final last = _page == _slides.length - 1;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _finish();
      },
      child: Scaffold(
        backgroundColor: cs.surface,
        body: SafeArea(
          child: Column(
            children: [
              Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 16, 0),
                  child: TextButton(
                    onPressed: _finish,
                    child: const Text('Atla'),
                  ),
                ),
              ),
              Expanded(
                child: PageView.builder(
                  controller: _ctl,
                  itemCount: _slides.length,
                  onPageChanged: (i) => setState(() => _page = i),
                  itemBuilder: (context, i) {
                    final s = _slides[i];
                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 32),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            width: 140,
                            height: 140,
                            decoration: BoxDecoration(
                              color: cs.primaryFixed,
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              s.icon,
                              size: 72,
                              color: cs.onPrimaryFixedVariant,
                            ),
                          ),
                          const SizedBox(height: 40),
                          Text(
                            s.title,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w700,
                              color: cs.onSurface,
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            s.text,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 15,
                              height: 22 / 15,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < _slides.length; i++)
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      margin: const EdgeInsets.symmetric(horizontal: 4),
                      width: i == _page ? 24 : 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: i == _page ? cs.primaryContainer : cs.outlineVariant,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
                child: SizedBox(
                  width: double.infinity,
                  height: 56,
                  child: FilledButton(
                    onPressed: _next,
                    child: Text(last ? 'Başla' : 'İleri'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
