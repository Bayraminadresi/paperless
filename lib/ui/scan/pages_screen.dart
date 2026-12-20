import 'dart:async';
import 'dart:io';
import 'dart:ui' show PathMetric;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperless/scan/session.dart';
import 'package:paperless/ui/library/library_screen.dart' show AppLogo;
import 'package:paperless/ui/scan/preview_screen.dart';
import 'package:paperless/ui/scan/save_options_screen.dart';

class PagesScreen extends StatefulWidget {
  const PagesScreen({super.key});

  @override
  State<PagesScreen> createState() => _PagesScreenState();
}

class _PagesScreenState extends State<PagesScreen> {
  final _scroll = ScrollController();
  Timer? _autoScroll;
  double _scrollSpeed = 0;

  @override
  void dispose() {
    _autoScroll?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  /// Sürüklerken parmak ekranın üst ya da alt kenarına yaklaşınca liste
  /// kendiliğinden kayar; kenara ne kadar yakınsa o kadar hızlı.
  void _onDragMove(Offset global) {
    final size = MediaQuery.sizeOf(context);
    const edge = 110.0;
    final top = MediaQuery.paddingOf(context).top + 64 + edge;
    final bottom = size.height - 96 - edge;
    final y = global.dy;
    _scrollSpeed = y < top
        ? -((top - y) / edge).clamp(0.0, 1.0) * 14
        : y > bottom
        ? ((y - bottom) / edge).clamp(0.0, 1.0) * 14
        : 0;
    if (_scrollSpeed == 0) {
      _autoScroll?.cancel();
      _autoScroll = null;
    } else {
      _autoScroll ??= Timer.periodic(const Duration(milliseconds: 16), (_) {
        if (!_scroll.hasClients) return;
        final pos = _scroll.position;
        final to = (pos.pixels + _scrollSpeed).clamp(
          pos.minScrollExtent,
          pos.maxScrollExtent,
        );
        if (to != pos.pixels) _scroll.jumpTo(to);
      });
    }
  }

  void _onDragEnd() {
    _autoScroll?.cancel();
    _autoScroll = null;
    _scrollSpeed = 0;
  }

  /// Sayfa kartı basılı tutulunca sürüklenir; başka bir kartın üstüne
  /// gelince sayfa oraya taşınır, ötekiler kayıp yer açar.
  Widget _draggableCard(
    BuildContext context,
    ColorScheme cs,
    TextTheme tt,
    ScanSession session,
    int i,
  ) {
    final page = session.pages[i];
    return LayoutBuilder(
      builder: (context, c) {
        final card = _pageCard(context, cs, tt, session, i);
        return DragTarget<PageDraft>(
          onWillAcceptWithDetails: (d) {
            final from = session.pages.indexOf(d.data);
            final to = session.pages.indexOf(page);
            if (from >= 0 && to >= 0 && from != to) {
              HapticFeedback.selectionClick();
              session.move(from, to);
            }
            return true;
          },
          builder: (context, _, _) => LongPressDraggable<PageDraft>(
            data: page,
            hapticFeedbackOnStart: true,
            onDragUpdate: (d) => _onDragMove(d.globalPosition),
            onDragEnd: (_) => _onDragEnd(),
            onDraggableCanceled: (_, _) => _onDragEnd(),
            feedback: Material(
              type: MaterialType.transparency,
              child: Transform.scale(
                scale: 1.06,
                child: SizedBox(
                  width: c.maxWidth,
                  height: c.maxHeight,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x40000000),
                          blurRadius: 24,
                          offset: Offset(0, 10),
                        ),
                      ],
                    ),
                    child: card,
                  ),
                ),
              ),
            ),
            childWhenDragging: CustomPaint(
              painter: _DashedRRectPainter(color: cs.primary),
              child: const SizedBox.expand(),
            ),
            child: card,
          ),
        );
      },
    );
  }

  static const _cardShadow = [
    BoxShadow(
      color: Color(0x0F1A1C1E),
      blurRadius: 24,
      spreadRadius: -4,
      offset: Offset(0, 8),
    ),
  ];

  void _remove(BuildContext context, int index) {
    final session = ScanSession.instance;
    session.removeAt(index);
    if (session.pages.isEmpty) {
      Navigator.of(context).popUntil(ModalRoute.withName('scan'));
    }
  }

  PreferredSizeWidget _appBar(BuildContext context, ColorScheme cs) {
    return AppBar(
      backgroundColor: cs.surface.withValues(alpha: 0.85),
      surfaceTintColor: const Color(0x00000000),
      elevation: 0,
      scrolledUnderElevation: 0,
      toolbarHeight: 64,
      centerTitle: true,
      leadingWidth: 104,
      leading: Row(
        children: [
          const SizedBox(width: 4),
          IconButton(
            tooltip: 'Geri',
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.arrow_back),
          ),
          const AppLogo(),
        ],
      ),
      title: Text(
        'Yeni belge',
        style: Theme.of(context).textTheme.titleMedium
            ?.copyWith(fontWeight: FontWeight.w700),
      ),
    );
  }

  Widget _pageCard(
    BuildContext context,
    ColorScheme cs,
    TextTheme tt,
    ScanSession session,
    int i,
  ) {
    final page = session.pages[i];
    final last = i == session.pages.length - 1;
    return Container(
      decoration: BoxDecoration(
        color: cs.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(16),
        boxShadow: _cardShadow,
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) =>
                        PreviewScreen(pageIndex: i, fromPages: true),
                  ),
                );
              },
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.file(
                          File(page.finalPath),
                          fit: BoxFit.cover,
                          cacheWidth: 300,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Sayfa ${i + 1}',
                            style: tt.labelSmall?.copyWith(
                              color: cs.onSurfaceVariant,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        _miniButton(
                          cs,
                          Icons.chevron_left,
                          i == 0 ? null : () => session.move(i, i - 1),
                        ),
                        _miniButton(
                          cs,
                          Icons.chevron_right,
                          last ? null : () => session.move(i, i + 1),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            top: 4,
            right: 4,
            child: Material(
              color: cs.surfaceContainerHigh,
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () => _remove(context, i),
                child: const SizedBox(
                  width: 32,
                  height: 32,
                  child: Icon(Icons.close, size: 16),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _miniButton(ColorScheme cs, IconData icon, VoidCallback? onTap) {
    return InkWell(
      customBorder: const CircleBorder(),
      onTap: onTap,
      child: SizedBox(
        width: 28,
        height: 28,
        child: Icon(
          icon,
          size: 20,
          color: onTap == null
              ? cs.onSurfaceVariant.withValues(alpha: 0.3)
              : cs.onSurfaceVariant,
        ),
      ),
    );
  }

  Widget _addTile(BuildContext context, ColorScheme cs, TextTheme tt) {
    return CustomPaint(
      painter: _DashedRRectPainter(color: cs.outlineVariant),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () =>
            Navigator.of(context).popUntil(ModalRoute.withName('scan')),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.add_a_photo, size: 28, color: cs.primary),
              const SizedBox(height: 4),
              Text(
                'Sayfa ekle',
                style: tt.labelMedium?.copyWith(
                  color: cs.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bottomBar(BuildContext context, ColorScheme cs, TextTheme tt) {
    return Container(
      color: cs.surface.withValues(alpha: 0.9),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 56,
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: cs.primaryContainer,
                    foregroundColor: cs.onPrimaryContainer,
                    shape: const StadiumBorder(),
                    textStyle: tt.labelLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const SaveOptionsScreen(),
                      ),
                    );
                  },
                  icon: const Icon(Icons.arrow_forward, size: 22),
                  label: const Text('Devam'),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  'Yalnızca bu cihazda saklanır',
                  textAlign: TextAlign.center,
                  style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = ScanSession.instance;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        final pages = session.pages;
        return Scaffold(
          appBar: _appBar(context, cs),
          body: ListView(
            controller: _scroll,
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
            children: [
              Row(
                children: [
                  Text(
                    'Sayfalar',
                    style: tt.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: cs.primaryFixed,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      '${pages.length}',
                      style: tt.labelSmall?.copyWith(
                        color: cs.onPrimaryFixedVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              if (pages.length > 1) ...[
                const SizedBox(height: 4),
                Text(
                  'Sırayı değiştirmek için sayfaya basılı tut ve sürükle',
                  style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
              const SizedBox(height: 12),
              // Kartlar sayfa kimliğiyle anahtarlanır: sıra değişirken
              // sürüklenen kartın durumu kaybolmaz.
              GridView.count(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisCount: 2,
                mainAxisSpacing: 16,
                crossAxisSpacing: 16,
                childAspectRatio: 3 / 4,
                children: [
                  for (var i = 0; i < pages.length; i++)
                    KeyedSubtree(
                      key: ValueKey(pages[i].id),
                      child: _draggableCard(context, cs, tt, session, i),
                    ),
                  _addTile(context, cs, tt),
                ],
              ),
            ],
          ),
          bottomNavigationBar: _bottomBar(context, cs, tt),
        );
      },
    );
  }
}

class _DashedRRectPainter extends CustomPainter {
  final Color color;
  const _DashedRRectPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(16)),
      );
    const dash = 8.0;
    const gap = 6.0;
    for (final PathMetric m in path.computeMetrics()) {
      var d = 0.0;
      while (d < m.length) {
        canvas.drawPath(m.extractPath(d, d + dash), paint);
        d += dash + gap;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedRRectPainter old) => old.color != color;
}
