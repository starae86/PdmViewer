import 'package:flutter/material.dart';

class ProjectFolderIcon extends StatelessWidget {
  const ProjectFolderIcon({
    super.key,
    required this.expanded,
    required this.color,
  });

  final bool expanded;
  final Color color;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: const Size(18, 18),
    painter: _FolderPainter(expanded: expanded, color: color),
  );
}

class _FolderPainter extends CustomPainter {
  const _FolderPainter({required this.expanded, required this.color});

  final bool expanded;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    final pen = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final back = Path()
      ..moveTo(3, 19)
      ..quadraticBezierTo(2, 19, 2, 17)
      ..lineTo(2, 6)
      ..quadraticBezierTo(2, 4, 4, 4)
      ..lineTo(9, 4)
      ..lineTo(11.5, 6.5)
      ..lineTo(19, 6.5)
      ..quadraticBezierTo(21, 6.5, 21, 8.5);
    if (expanded) {
      back.lineTo(21, 10);
      canvas.drawPath(back, pen);
      canvas.drawPath(
        Path()
          ..moveTo(3, 19)
          ..lineTo(6, 11)
          ..quadraticBezierTo(6.4, 10, 7.5, 10)
          ..lineTo(21, 10)
          ..quadraticBezierTo(23, 10, 22, 12)
          ..lineTo(19.5, 18)
          ..quadraticBezierTo(19, 19, 18, 19)
          ..close(),
        pen,
      );
    } else {
      back
        ..lineTo(21, 17)
        ..quadraticBezierTo(21, 19, 19, 19)
        ..close();
      canvas.drawPath(back, pen);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _FolderPainter oldDelegate) =>
      expanded != oldDelegate.expanded || color != oldDelegate.color;
}

class PowerDesignerPdmIcon extends StatelessWidget {
  const PowerDesignerPdmIcon({super.key});

  @override
  Widget build(BuildContext context) => Image.asset(
    'assets/logo-powerdesigner.png',
    width: 18,
    height: 18,
    semanticLabel: 'PowerDesigner PDM',
    filterQuality: FilterQuality.medium,
  );
}

class ProjectTableIcon extends StatelessWidget {
  const ProjectTableIcon({super.key, required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: const Size(18, 18), painter: _TablePainter(color));
}

class _TablePainter extends CustomPainter {
  const _TablePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    final outline = RRect.fromRectAndRadius(
      const Rect.fromLTRB(3, 4, 21, 20),
      const Radius.circular(2),
    );
    canvas.save();
    canvas.clipRRect(outline);
    canvas.drawRect(
      const Rect.fromLTRB(3, 4, 21, 9),
      Paint()..color = color.withValues(alpha: 0.14),
    );
    canvas.restore();
    final pen = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    canvas.drawRRect(outline, pen);
    canvas.drawLine(const Offset(3, 9), const Offset(21, 9), pen);
    canvas.drawLine(const Offset(3, 14.5), const Offset(21, 14.5), pen);
    canvas.drawLine(const Offset(10, 9), const Offset(10, 20), pen);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _TablePainter oldDelegate) =>
      color != oldDelegate.color;
}
