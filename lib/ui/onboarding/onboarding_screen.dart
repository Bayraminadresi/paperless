import 'package:material_ui/material_ui.dart';
import 'package:paperless/services.dart';
import 'package:paperless/ui/home_shell.dart';
import 'package:paperless/ui/library/library_screen.dart' show AppLogo;
import 'package:paperless/ui/widgets/tour_kit.dart';

/// İlk açılış turu: her sayfada özelliği gösteren çizimli panel, kısa başlık
/// ve metin. [replay] true ise Ayarlar'dan açılmıştır: bitince yalnız geri
/// döner, `onboarding_done` değişmez.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key, this.replay = false});

  final bool replay;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  bool _finishing = false;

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

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _finish();
      },
      child: TourScaffold(
        skipLabel: 'Atla',
        nextLabel: 'İleri',
        startLabel: widget.replay ? 'Kapat' : 'Başla',
        startIcon: widget.replay ? Icons.check : Icons.document_scanner,
        onDone: _finish,
        pages: [
          TourPageData(
            panel: cs.primaryContainer,
            art: const _WelcomeArt(),
            title: "Paperless'a hoş geldin",
            text:
                'Kâğıt belgelerini telefonunla tara, düzenle, PDF yap. '
                'İnternet gerekmez; her şey bu cihazda kalır.',
          ),
          TourPageData(
            panel: cs.secondaryContainer,
            art: const _AutoArt(),
            title: 'Kendiliğinden çeker',
            text:
                'Otomatik modda kamerayı belgeye tut: kenarları bulur, sabit '
                'kalınca çeker ve kırpar. Ortada kâğıt yoksa çekmez. Galeriden '
                'birden çok fotoğrafı da bir seferde alabilirsin.',
          ),
          TourPageData(
            panel: cs.tertiaryContainer,
            art: const _BookArt(),
            title: 'Açık kitabı sayfa sayfa tara',
            text:
                'Sürekli modda kitabı aç: ortadaki kıvrımdan ikiye ayırır, '
                'önce sol sonra sağ sayfayı ekler. Sayfayı çevirince devam '
                'eder, aynı sayfayı iki kez almaz. Bitince "Bitir"e bas.',
          ),
          TourPageData(
            panel: cs.primaryContainer,
            art: const _EditArt(),
            title: 'Bir sayfayı düzenle, hepsine uygula',
            text:
                'Sayfalar listesinden bir sayfayı aç: kırp, döndür, filtre, '
                'gölge kaldırma, filigran. ‹ › ile sıradakine geç; filtreyi '
                'tek dokunuşla tüm sayfalara uygula.',
          ),
          TourPageData(
            panel: cs.secondaryContainer,
            art: const _SignArt(),
            title: 'İmzala, kimliği tek sayfada',
            text:
                "İmzanı Ayarlar'daki İmzalarım'a bir kez çiz, belgede istediğin "
                'yere koy. Kimlik modu kartın ön ve arka yüzünü tek A4 '
                'sayfada birleştirir.',
          ),
          TourPageData(
            panel: cs.tertiaryContainer,
            art: const _SearchArt(),
            title: 'Aranabilir PDF',
            text:
                '"Metni tanı" açıkken kaydedilen PDF\'in içinde arama yapılır. '
                'OCR ile metni seçip kopyala; belgeleri klasörlere ayır, PDF '
                'ya da JPG olarak paylaş.',
          ),
          TourPageData(
            panel: cs.primaryContainer,
            art: const TourPrivacyArt(
              icon: Icons.lock_outline,
              chips: [
                (Icons.wifi_off, 'İnternet yok'),
                (Icons.person_off_outlined, 'Hesap yok'),
                (Icons.block, 'Reklam yok'),
                (Icons.phone_android, 'Cihazında kalır'),
              ],
            ),
            title: 'Belgelerin sende kalır',
            text:
                'Taramalar hiçbir sunucuya gönderilmez. Metin tanıma da '
                'telefonun içinde çalışır.',
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------ çizimler

const _blue = Color(0xFF1976D2);
const _green = Color(0xFF2E9E5B);
const _ink = Color(0xFF9AA3AE);

/// Beyaz kâğıt sayfası; içinde yazı satırları.
class _Paper extends StatelessWidget {
  const _Paper({
    required this.width,
    required this.height,
    this.lines = 6,
    this.tint = Colors.white,
    this.radius = 6,
  });

  final double width, height;
  final int lines;
  final Color tint;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final pad = width * 0.14;
    return Container(
      width: width,
      height: height,
      padding: EdgeInsets.fromLTRB(pad, pad, pad, pad),
      decoration: BoxDecoration(
        color: tint,
        borderRadius: BorderRadius.circular(radius),
        boxShadow: const [
          BoxShadow(
            color: Color(0x22000000),
            blurRadius: 8,
            offset: Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          for (var i = 0; i < lines; i++)
            TourLine((width - 2 * pad) * (i % 3 == 2 ? 0.6 : 1.0), 3, _ink),
        ],
      ),
    );
  }
}

class _WelcomeArt extends StatelessWidget {
  const _WelcomeArt();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const _Paper(width: 70, height: 92),
          const SizedBox(width: 18),
          const TourArrow(),
          const SizedBox(width: 18),
          Transform.scale(scale: 2.4, child: const AppLogo()),
          const SizedBox(width: 30),
        ],
      ),
    );
  }
}

/// Telefonda kâğıt; çevresinde yeşil bulunan çerçeve, altta "Sabit tut".
class _AutoArt extends StatelessWidget {
  const _AutoArt();

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        TourPhone(
          width: 120,
          height: 210,
          screen: const Color(0xFF4A4F57),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Transform.rotate(
                angle: -0.06,
                child: Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    border: Border.all(color: _green, width: 3),
                    borderRadius: BorderRadius.circular(6),
                    color: _green.withValues(alpha: 0.18),
                  ),
                  child: const _Paper(width: 70, height: 96, lines: 7),
                ),
              ),
              const Positioned(
                bottom: 10,
                child: TourChip(icon: Icons.back_hand, label: 'Sabit tut'),
              ),
            ],
          ),
        ),
        const SizedBox(width: 14),
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: const [
            TourChip(icon: Icons.crop_free, label: 'Kenarı bulur'),
            SizedBox(height: 10),
            TourChip(icon: Icons.camera, label: 'Kendisi çeker'),
            SizedBox(height: 10),
            TourChip(icon: Icons.photo_library, label: 'Galeriden toplu'),
          ],
        ),
      ],
    );
  }
}

/// Açık kitap: ortada koyu kıvrım çizgisi, sol sayfa 1, sağ sayfa 2.
class _BookArt extends StatelessWidget {
  const _BookArt();

  @override
  Widget build(BuildContext context) {
    Widget page(String n, Color frame) => Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        border: Border.all(color: frame, width: 3),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          const _Paper(width: 86, height: 118, lines: 8, radius: 3),
          Container(
            width: 30,
            height: 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: frame, shape: BoxShape.circle),
            child: Text(
              n,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
                fontSize: 16,
              ),
            ),
          ),
        ],
      ),
    );
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            page('1', _blue),
            Container(width: 7, height: 132, color: const Color(0xFF2B2E33)),
            page('2', _green),
          ],
        ),
        const SizedBox(height: 14),
        const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TourChip(icon: Icons.vertical_split, label: 'Kıvrımdan ayırır'),
            SizedBox(width: 8),
            TourChip(icon: Icons.auto_stories, label: 'Çevir, devam'),
          ],
        ),
      ],
    );
  }
}

/// Üç sayfa: biri düzenlendi, filtre ok ile ötekilere geçer.
class _EditArt extends StatelessWidget {
  const _EditArt();

  @override
  Widget build(BuildContext context) {
    const gray = Color(0xFFE9ECEF);
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                const _Paper(width: 78, height: 104, lines: 7),
                Positioned(
                  right: -10,
                  top: -10,
                  child: Container(
                    width: 30,
                    height: 30,
                    decoration: const BoxDecoration(
                      color: _blue,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.palette,
                      size: 18,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(width: 16),
            const TourArrow(),
            const SizedBox(width: 16),
            const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _Paper(width: 50, height: 66, lines: 4, tint: gray),
                SizedBox(height: 8),
                _Paper(width: 50, height: 66, lines: 4, tint: gray),
              ],
            ),
            const SizedBox(width: 8),
            const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _Paper(width: 50, height: 66, lines: 4, tint: gray),
                SizedBox(height: 8),
                _Paper(width: 50, height: 66, lines: 4, tint: gray),
              ],
            ),
          ],
        ),
        const SizedBox(height: 16),
        const TourChip(icon: Icons.done_all, label: 'Tüm sayfalara uygula'),
      ],
    );
  }
}

/// İmzalı sayfa ve iki yüzü tek sayfada kimlik kartı.
class _SignArt extends StatelessWidget {
  const _SignArt();

  @override
  Widget build(BuildContext context) {
    Widget card(bool back) => Container(
      width: 64,
      height: 40,
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: const Color(0xFFDDE8F5),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: _blue, width: 1.5),
      ),
      child: back
          ? const Column(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                TourLine(50, 3, _ink),
                TourLine(50, 3, _ink),
                TourLine(30, 3, _ink),
              ],
            )
          : const Row(
              children: [
                Icon(Icons.person, size: 26, color: _blue),
                SizedBox(width: 4),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [TourLine(22, 3, _ink), TourLine(16, 3, _ink)],
                  ),
                ),
              ],
            ),
    );
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Stack(
          children: [
            const _Paper(width: 96, height: 128, lines: 6),
            const Positioned(
              right: 10,
              bottom: 14,
              child: Icon(Icons.gesture, size: 40, color: _blue),
            ),
          ],
        ),
        const SizedBox(width: 22),
        Container(
          width: 96,
          height: 128,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(6),
            boxShadow: const [
              BoxShadow(
                color: Color(0x22000000),
                blurRadius: 8,
                offset: Offset(0, 3),
              ),
            ],
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [card(false), card(true)],
          ),
        ),
      ],
    );
  }
}

/// PDF sayfasında arama: bulunan kelime sarıyla işaretli.
class _SearchArt extends StatelessWidget {
  const _SearchArt();

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Container(
          width: 200,
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(17),
            boxShadow: const [
              BoxShadow(
                color: Color(0x22000000),
                blurRadius: 6,
                offset: Offset(0, 2),
              ),
            ],
          ),
          child: const Row(
            children: [
              Icon(Icons.search, size: 18, color: _blue),
              SizedBox(width: 6),
              Text(
                'fatura',
                style: TextStyle(fontSize: 13, color: Color(0xFF333333)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Container(
          width: 150,
          height: 150,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(6),
            boxShadow: const [
              BoxShadow(
                color: Color(0x22000000),
                blurRadius: 8,
                offset: Offset(0, 3),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              const Text(
                'PDF',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFFD32F2F),
                ),
              ),
              const TourLine(118, 3, _ink),
              Row(
                children: [
                  const TourLine(40, 3, _ink),
                  const SizedBox(width: 6),
                  Container(
                    width: 40,
                    height: 10,
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFD54F),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(width: 6),
                  const TourLine(26, 3, _ink),
                ],
              ),
              const TourLine(118, 3, _ink),
              const TourLine(80, 3, _ink),
            ],
          ),
        ),
      ],
    );
  }
}
