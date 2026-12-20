import 'package:material_ui/material_ui.dart';
import 'package:paperless/data/document_files.dart';
import 'package:paperless/services.dart';
import 'package:paperless/ui/home_shell.dart';
import 'package:paperless/ui/onboarding/onboarding_screen.dart';

/// Tasarımdaki (home.html) sabit mavi renk paleti.
const ColorScheme _lightScheme = ColorScheme(
  brightness: Brightness.light,
  primary: Color(0xFF0053A1),
  onPrimary: Color(0xFFFFFFFF),
  primaryContainer: Color(0xFF0B6BCB),
  onPrimaryContainer: Color(0xFFE8EEFF),
  primaryFixed: Color(0xFFD6E3FF),
  primaryFixedDim: Color(0xFFA8C8FF),
  onPrimaryFixed: Color(0xFF001B3D),
  onPrimaryFixedVariant: Color(0xFF00468A),
  secondary: Color(0xFF005FAF),
  onSecondary: Color(0xFFFFFFFF),
  secondaryContainer: Color(0xFF54A0FE),
  onSecondaryContainer: Color(0xFF003567),
  secondaryFixed: Color(0xFFD4E3FF),
  secondaryFixedDim: Color(0xFFA5C8FF),
  onSecondaryFixed: Color(0xFF001C3A),
  onSecondaryFixedVariant: Color(0xFF004786),
  tertiary: Color(0xFF51545B),
  onTertiary: Color(0xFFFFFFFF),
  tertiaryContainer: Color(0xFF696C74),
  onTertiaryContainer: Color(0xFFECEEF7),
  tertiaryFixed: Color(0xFFE0E2EB),
  tertiaryFixedDim: Color(0xFFC4C6CF),
  onTertiaryFixed: Color(0xFF181C22),
  onTertiaryFixedVariant: Color(0xFF43474E),
  error: Color(0xFFBA1A1A),
  onError: Color(0xFFFFFFFF),
  errorContainer: Color(0xFFFFDAD6),
  onErrorContainer: Color(0xFF93000A),
  surface: Color(0xFFF8F9FA),
  onSurface: Color(0xFF191C1D),
  onSurfaceVariant: Color(0xFF414752),
  surfaceDim: Color(0xFFD9DADB),
  surfaceBright: Color(0xFFF8F9FA),
  surfaceContainerLowest: Color(0xFFFFFFFF),
  surfaceContainerLow: Color(0xFFF3F4F5),
  surfaceContainer: Color(0xFFEDEEEF),
  surfaceContainerHigh: Color(0xFFE7E8E9),
  surfaceContainerHighest: Color(0xFFE1E3E4),
  outline: Color(0xFF727784),
  outlineVariant: Color(0xFFC1C6D4),
  inverseSurface: Color(0xFF2E3132),
  onInverseSurface: Color(0xFFF0F1F2),
  inversePrimary: Color(0xFFA8C8FF),
  surfaceTint: Color(0xFF005EB5),
);

class PaperlessApp extends StatelessWidget {
  const PaperlessApp({super.key});

  @override
  Widget build(BuildContext context) {
    final darkScheme = ColorScheme.fromSeed(
      seedColor: _lightScheme.primary,
      brightness: Brightness.dark,
    );

    return MaterialApp(
      title: 'Paperless',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: _lightScheme,
        scaffoldBackgroundColor: _lightScheme.surface,
      ),
      darkTheme: ThemeData(useMaterial3: true, colorScheme: darkScheme),
      themeMode: ThemeMode.system,
      home: const _OnboardingGate(),
    );
  }
}

/// İlk açılışta tanıtımı, sonra ana ekranı gösterir.
class _OnboardingGate extends StatefulWidget {
  const _OnboardingGate();

  @override
  State<_OnboardingGate> createState() => _OnboardingGateState();
}

class _OnboardingGateState extends State<_OnboardingGate> {
  final Future<String> _done =
      Services.settings.get('onboarding_done', 'false');

  @override
  void initState() {
    super.initState();
    // Açılışı yavaşlatmasın: metni olmayan eski belgeler biraz sonra tanınır.
    Future.delayed(const Duration(seconds: 5), DocumentFiles.backfillText);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String>(
      future: _done,
      builder: (context, snap) {
        if (!snap.hasData) return const Scaffold();
        return snap.data == 'true'
            ? const HomeShell()
            : const OnboardingScreen();
      },
    );
  }
}
