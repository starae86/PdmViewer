import 'package:flutter/material.dart';

class SidebarToggleIcon extends StatelessWidget {
  const SidebarToggleIcon({
    super.key,
    required this.visible,
    required this.color,
  });

  final bool visible;
  final Color color;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: const Size(20, 20),
    painter: _SidebarPainter(visible: visible, color: color),
  );
}

class _SidebarPainter extends CustomPainter {
  const _SidebarPainter({required this.visible, required this.color});

  final bool visible;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    final frame = RRect.fromRectAndRadius(
      const Rect.fromLTRB(2, 3.5, 22, 20.5),
      const Radius.circular(3.5),
    );
    final pen = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    canvas.drawRRect(frame, pen);
    if (visible) {
      canvas.drawLine(const Offset(8, 4), const Offset(8, 20), pen);
    } else {
      canvas.drawLine(const Offset(6, 8), const Offset(6, 16), pen);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _SidebarPainter oldDelegate) =>
      visible != oldDelegate.visible || color != oldDelegate.color;
}
