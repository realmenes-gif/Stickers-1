import 'dart:math';

import 'package:flutter/material.dart';

/// Recuadro de recorte que se arrastra (mover) y se estira desde las esquinas.
///
/// [crop] está en coordenadas relativas (0 a 1) del área que ocupa la imagen
/// ([mediaRect], en píxeles de pantalla). Con [keepSquare] el recorte queda
/// cuadrado de verdad; con [circle] además se dibuja como círculo.
class CropOverlay extends StatefulWidget {
  const CropOverlay({
    super.key,
    required this.mediaRect,
    required this.crop,
    required this.keepSquare,
    required this.circle,
    required this.onChanged,
  });

  final Rect mediaRect;
  final Rect crop;
  final bool keepSquare;
  final bool circle;
  final ValueChanged<Rect> onChanged;

  @override
  State<CropOverlay> createState() => _CropOverlayState();
}

enum _Drag { none, move, tl, tr, bl, br }

class _CropOverlayState extends State<CropOverlay> {
  static const _handleHit = 34.0;
  static const _minSide = 36.0;
  _Drag _drag = _Drag.none;

  Rect get _px {
    final m = widget.mediaRect, c = widget.crop;
    return Rect.fromLTWH(m.left + c.left * m.width, m.top + c.top * m.height, c.width * m.width, c.height * m.height);
  }

  void _emit(Rect px) {
    final m = widget.mediaRect;
    widget.onChanged(Rect.fromLTWH(
      (px.left - m.left) / m.width,
      (px.top - m.top) / m.height,
      px.width / m.width,
      px.height / m.height,
    ));
  }

  void _onStart(DragStartDetails d) {
    final r = _px, p = d.localPosition;
    final corners = {
      _Drag.tl: r.topLeft,
      _Drag.tr: r.topRight,
      _Drag.bl: r.bottomLeft,
      _Drag.br: r.bottomRight,
    };
    for (final e in corners.entries) {
      if ((e.value - p).distance <= _handleHit) {
        _drag = e.key;
        return;
      }
    }
    _drag = r.contains(p) ? _Drag.move : _Drag.none;
  }

  void _onUpdate(DragUpdateDetails d) {
    final m = widget.mediaRect;
    final r = _px;
    final delta = d.delta;

    if (_drag == _Drag.move) {
      final left = (r.left + delta.dx).clamp(m.left, m.right - r.width);
      final top = (r.top + delta.dy).clamp(m.top, m.bottom - r.height);
      _emit(Rect.fromLTWH(left, top, r.width, r.height));
      return;
    }
    if (_drag == _Drag.none) return;

    // Esquina que se mueve y esquina fija (opuesta).
    final (Offset moving, Offset anchor, double sx, double sy) = switch (_drag) {
      _Drag.tl => (r.topLeft, r.bottomRight, -1.0, -1.0),
      _Drag.tr => (r.topRight, r.bottomLeft, 1.0, -1.0),
      _Drag.bl => (r.bottomLeft, r.topRight, -1.0, 1.0),
      _ => (r.bottomRight, r.topLeft, 1.0, 1.0),
    };

    if (widget.keepSquare) {
      final side = r.width;
      final grow = (delta.dx * sx + delta.dy * sy) / 2;
      final maxSide = min(sx > 0 ? m.right - anchor.dx : anchor.dx - m.left, sy > 0 ? m.bottom - anchor.dy : anchor.dy - m.top);
      final s = (side + grow).clamp(min(_minSide, maxSide), maxSide);
      _emit(Rect.fromPoints(anchor, anchor + Offset(sx * s, sy * s)));
      return;
    }

    final next = Offset(
      (moving.dx + delta.dx).clamp(m.left, m.right),
      (moving.dy + delta.dy).clamp(m.top, m.bottom),
    );
    final rect = Rect.fromPoints(anchor, next);
    if (rect.width < _minSide || rect.height < _minSide) return;
    // Mantener la esquina del mismo lado (no dejar que se "dé vuelta").
    if ((next.dx - anchor.dx) * sx <= 0 || (next.dy - anchor.dy) * sy <= 0) return;
    _emit(rect);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: _onStart,
      onPanUpdate: _onUpdate,
      onPanEnd: (_) => _drag = _Drag.none,
      child: CustomPaint(
        size: Size.infinite,
        painter: _CropPainter(_px, widget.circle),
      ),
    );
  }
}

class _CropPainter extends CustomPainter {
  _CropPainter(this.rect, this.circle);
  final Rect rect;
  final bool circle;

  @override
  void paint(Canvas canvas, Size size) {
    final hole = Path();
    if (circle) {
      hole.addOval(rect);
    } else {
      hole.addRect(rect);
    }
    final shade = Path.combine(PathOperation.difference, Path()..addRect(Offset.zero & size), hole);
    canvas.drawPath(shade, Paint()..color = Colors.black.withValues(alpha: 0.55));

    final line = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawPath(hole, line);
    if (circle) canvas.drawRect(rect, line..color = Colors.white54..strokeWidth = 1);

    // Líneas de tercios para encuadrar.
    final thin = Paint()
      ..color = Colors.white38
      ..strokeWidth = 1;
    for (var i = 1; i < 3; i++) {
      final x = rect.left + rect.width * i / 3, y = rect.top + rect.height * i / 3;
      canvas.drawLine(Offset(x, rect.top), Offset(x, rect.bottom), thin);
      canvas.drawLine(Offset(rect.left, y), Offset(rect.right, y), thin);
    }

    final handle = Paint()..color = Colors.white;
    for (final c in [rect.topLeft, rect.topRight, rect.bottomLeft, rect.bottomRight]) {
      canvas.drawCircle(c, 9, handle);
      canvas.drawCircle(c, 9, Paint()
        ..color = Colors.black26
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1);
    }
  }

  @override
  bool shouldRepaint(_CropPainter old) => old.rect != rect || old.circle != circle;
}
