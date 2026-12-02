import 'package:material_ui/material_ui.dart';

/// QuickScan logosu (36x36, mavi yuvarlak kare + belge). Tasarımdaki SVG'nin
/// birebir karşılığı.
class QuickLogo extends StatelessWidget {
  const QuickLogo({super.key});

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      width: 36,
      height: 36,
      child: CustomPaint(painter: _QuickLogoPainter()),
    );
  }
}

class _QuickLogoPainter extends CustomPainter {
  const _QuickLogoPainter();

  @override
  void paint(Canvas canvas, Size size) {
    const blue = Color(0xFF1976D2);
    final bg = Paint()..color = blue;
    final white = Paint()..color = Colors.white;

    RRect rr(double x, double y, double w, double h, double r) =>
        RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(r));

    canvas.drawRRect(rr(0, 0, 36, 36, 10), bg);
    canvas.drawRRect(rr(10, 8, 16, 20, 3), white);
    canvas.drawRRect(rr(13, 13, 10, 2, 1), bg);
    canvas.drawRRect(rr(13, 17.5, 10, 2, 1), bg);
    canvas.drawRRect(rr(13, 22, 6, 2, 1), bg);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
