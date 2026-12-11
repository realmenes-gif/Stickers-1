import 'dart:io';

import 'package:flutter/material.dart';

import 'theme.dart';

/// Fondo a cuadros que indica transparencia.
class Checkerboard extends StatelessWidget {
  const Checkerboard({super.key, required this.child, this.radius = 24, this.dark = false});
  final Widget child;
  final double radius;
  /// Cuadros oscuros, como el fondo del chat: así se ve un borde blanco o claro.
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final c = SLColors.of(context);
    final (a, b) = dark ? (const Color(0xFF2A2A2E), const Color(0xFF38383D)) : (c.tile, c.checker);
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: CustomPaint(painter: _CheckerPainter(a, b), child: child),
    );
  }
}

class _CheckerPainter extends CustomPainter {
  _CheckerPainter(this.a, this.b);
  final Color a, b;

  @override
  void paint(Canvas canvas, Size size) {
    const s = 12.0;
    canvas.drawRect(Offset.zero & size, Paint()..color = a);
    final p = Paint()..color = b;
    for (var y = 0; y * s < size.height; y++) {
      for (var x = (y % 2); x * s < size.width; x += 2) {
        canvas.drawRect(Rect.fromLTWH(x * s, y * s, s, s), p);
      }
    }
  }

  @override
  bool shouldRepaint(_CheckerPainter old) => old.a != a || old.b != b;
}

/// Miniatura de sticker con marca de sonido opcional.
class StickerTile extends StatelessWidget {
  const StickerTile({super.key, required this.file, this.hasSound = false, this.size, this.animated = false});
  final File file;
  final bool hasSound;
  final double? size;
  final bool animated;

  @override
  Widget build(BuildContext context) {
    final c = SLColors.of(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: c.tile, borderRadius: BorderRadius.circular(14)),
      padding: const EdgeInsets.all(6),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Image.file(file, fit: BoxFit.contain, gaplessPlayback: true, errorBuilder: (_, _, _) => const SizedBox()),
          if (hasSound) const Positioned(left: 0, bottom: 0, child: SoundBadge()),
        ],
      ),
    );
  }
}

class SoundBadge extends StatelessWidget {
  const SoundBadge({super.key, this.size = 18});
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: const BoxDecoration(color: ink, shape: BoxShape.circle),
        child: Icon(Icons.volume_up_rounded, size: size * 0.62, color: lime, semanticLabel: 'Con sonido'),
      );
}

/// Encabezado de los pasos (Paso 1 de 3…).
class StepTitle extends StatelessWidget {
  const StepTitle(this.title, this.step, {super.key});
  final String title;
  final String step;

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(title),
          Text(step, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: SLColors.of(context).muted)),
        ],
      );
}

class SectionCard extends StatelessWidget {
  const SectionCard({super.key, required this.child, this.padding = const EdgeInsets.all(16)});
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final c = SLColors.of(context);
    return Container(
      padding: padding,
      decoration: BoxDecoration(color: c.card, border: Border.all(color: c.line), borderRadius: BorderRadius.circular(20)),
      child: child,
    );
  }
}

/// Selector tipo "pastillas" (tabs del diseño).
class PillTabs<T> extends StatelessWidget {
  const PillTabs({super.key, required this.items, required this.value, required this.onChanged});
  final List<(T, String)> items;
  final T value;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = SLColors.of(context);
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: c.card, border: Border.all(color: c.line), borderRadius: BorderRadius.circular(16)),
      child: Row(
        children: [
          for (final (v, label) in items)
            Expanded(
              child: Semantics(
                selected: v == value,
                button: true,
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => onChanged(v),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    height: 44,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: v == value ? lime : Colors.transparent, borderRadius: BorderRadius.circular(12)),
                    child: Text(label,
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: v == value ? ink : c.soft)),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

void showMessage(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}
