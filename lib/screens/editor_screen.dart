import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../media.dart';
import '../theme.dart';
import '../widgets.dart';
import 'sound_screen.dart';

enum _Tool { frame, background, text, speed }

class EditorScreen extends StatefulWidget {
  const EditorScreen({super.key, required this.spec});
  final EditSpec spec;

  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen> {
  VideoPlayerController? _video;
  _Tool _tool = _Tool.frame;
  late final TextEditingController _text = TextEditingController(text: widget.spec.text);

  EditSpec get s => widget.spec;

  @override
  void initState() {
    super.initState();
    if (!s.isImage) {
      final v = VideoPlayerController.file(File(s.source));
      _video = v;
      v.initialize().then((_) async {
        await v.setVolume(0);
        await v.seekTo(_d(s.start));
        await v.play();
        v.addListener(_loop);
        if (mounted) setState(() {});
      });
    }
  }

  Duration _d(double sec) => Duration(milliseconds: (sec * 1000).round());

  void _loop() {
    final v = _video;
    if (v == null || !v.value.isInitialized) return;
    final pos = v.value.position.inMilliseconds / 1000;
    if (pos >= s.end || pos < s.start - 0.3 || v.value.isCompleted) {
      v.seekTo(_d(s.start));
      if (!v.value.isPlaying) v.play();
    }
  }

  @override
  void dispose() {
    _video?.removeListener(_loop);
    _video?.dispose();
    _text.dispose();
    super.dispose();
  }

  void _setRange(RangeValues r) {
    var start = r.start, end = r.end;
    // WhatsApp: máximo 10 s de animación (ya aplicada la velocidad).
    final maxRaw = WaLimits.maxAnimationSeconds * s.speed;
    if (end - start > maxRaw) {
      if ((start - s.start).abs() > 0.001) {
        end = start + maxRaw;
      } else {
        start = end - maxRaw;
      }
    }
    if (end - start < 0.3) return;
    setState(() {
      s.start = start;
      s.end = end;
    });
  }

  void _setSpeed(double v) {
    setState(() {
      s.speed = v;
      final maxRaw = WaLimits.maxAnimationSeconds * v;
      if (s.end - s.start > maxRaw) s.end = s.start + maxRaw;
    });
    _video?.setPlaybackSpeed(v);
  }

  String _fmt(double sec) {
    final m = sec ~/ 60;
    final r = sec - m * 60;
    return '$m:${r.toStringAsFixed(1).padLeft(4, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final c = SLColors.of(context);
    final v = _video;
    final ext = s.isImage ? 'Imagen' : 'Video';

    Widget preview;
    if (s.isImage) {
      preview = Image.file(File(s.source), fit: s.fill ? BoxFit.cover : BoxFit.contain);
    } else if (v != null && v.value.isInitialized) {
      preview = FittedBox(
        fit: s.fill ? BoxFit.cover : BoxFit.contain,
        clipBehavior: Clip.hardEdge,
        child: SizedBox(width: v.value.size.width, height: v.value.size.height, child: VideoPlayer(v)),
      );
    } else {
      preview = const Center(child: CircularProgressIndicator());
    }

    return Scaffold(
      appBar: AppBar(
        title: const StepTitle('Editar', 'Paso 1 de 3'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Chip(label: Text(ext, style: TextStyle(fontSize: 12, color: c.soft)), side: BorderSide(color: c.line), backgroundColor: c.card),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                children: [
                  AspectRatio(
                    aspectRatio: 1,
                    child: Checkerboard(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          preview,
                          if (s.text.trim().isNotEmpty)
                            Align(
                              alignment: const Alignment(0, 0.85),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 16),
                                child: Text(
                                  s.text,
                                  textAlign: TextAlign.center,
                                  maxLines: 3,
                                  style: TextStyle(
                                    fontSize: 36,
                                    fontWeight: FontWeight.w900,
                                    color: s.textColor,
                                    shadows: const [Shadow(blurRadius: 4, color: Colors.black54)],
                                  ),
                                ),
                              ),
                            ),
                          Positioned(
                            top: 12,
                            left: 12,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                              decoration: BoxDecoration(color: ink, borderRadius: BorderRadius.circular(999)),
                              child: const Text('512 × 512', style: TextStyle(fontSize: 12, color: Colors.white, fontWeight: FontWeight.w600)),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  if (!s.isImage) ...[
                    Row(
                      children: [
                        Text('Recorte', style: TextStyle(fontSize: 13, color: c.muted)),
                        const Spacer(),
                        Text('${_fmt(s.start)} – ${_fmt(s.end)} · ', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                        Text('${s.clipSeconds.toStringAsFixed(1)} s',
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: c.accentText)),
                      ],
                    ),
                    RangeSlider(
                      values: RangeValues(s.start, s.end),
                      min: 0,
                      max: max(s.duration, 0.5),
                      onChanged: _setRange,
                      onChangeEnd: (_) => _video?.seekTo(_d(s.start)),
                    ),
                    Text('WhatsApp acepta hasta 10 s de animación por sticker.', style: TextStyle(fontSize: 12, color: c.muted)),
                    const SizedBox(height: 18),
                  ],
                  Row(
                    children: [
                      _ToolButton(icon: Icons.crop_rounded, label: 'Encuadre', selected: _tool == _Tool.frame, onTap: () => setState(() => _tool = _Tool.frame)),
                      _ToolButton(icon: Icons.auto_fix_high_outlined, label: 'Quitar fondo', selected: _tool == _Tool.background, onTap: () => setState(() => _tool = _Tool.background)),
                      _ToolButton(icon: Icons.title_rounded, label: 'Texto', selected: _tool == _Tool.text, onTap: () => setState(() => _tool = _Tool.text)),
                      if (!s.isImage)
                        _ToolButton(icon: Icons.speed_rounded, label: 'Velocidad', selected: _tool == _Tool.speed, onTap: () => setState(() => _tool = _Tool.speed)),
                    ],
                  ),
                  const SizedBox(height: 14),
                  _toolPanel(c),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: FilledButton.icon(
                iconAlignment: IconAlignment.end,
                icon: const Icon(Icons.arrow_forward_rounded),
                label: const Text('Siguiente: sonido'),
                onPressed: () {
                  _video?.pause();
                  Navigator.of(context).push(MaterialPageRoute(builder: (_) => SoundScreen(spec: s))).then((_) => _video?.play());
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _toolPanel(SLColors c) {
    switch (_tool) {
      case _Tool.frame:
        return PillTabs<bool>(
          items: const [(false, 'Ajustar'), (true, 'Llenar')],
          value: s.fill,
          onChanged: (v) => setState(() => s.fill = v),
        );
      case _Tool.background:
        return SectionCard(
          child: Text(
            'Quitar el fondo automáticamente llega en una próxima versión. Por ahora, si tu video ya tiene fondo transparente o liso, usá «Ajustar».',
            style: TextStyle(color: c.muted, height: 1.4),
          ),
        );
      case _Tool.text:
        const colors = [Colors.white, Colors.black, lime, Color(0xFFFF8A5B), Color(0xFF5BC8FF), Color(0xFF9B87F5)];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _text,
              maxLength: 40,
              decoration: const InputDecoration(labelText: 'Texto del sticker'),
              onChanged: (t) => setState(() => s.text = t),
            ),
            Wrap(
              spacing: 10,
              children: [
                for (final col in colors)
                  Semantics(
                    label: 'Color',
                    selected: s.textColor == col,
                    button: true,
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () => setState(() => s.textColor = col),
                      child: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: col,
                          shape: BoxShape.circle,
                          border: Border.all(color: s.textColor == col ? c.violet : c.line, width: s.textColor == col ? 3 : 1),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        );
      case _Tool.speed:
        return PillTabs<double>(
          items: const [(0.5, '0.5×'), (1.0, '1×'), (1.5, '1.5×'), (2.0, '2×')],
          value: s.speed,
          onChanged: _setSpeed,
        );
    }
  }
}

class _ToolButton extends StatelessWidget {
  const _ToolButton({required this.icon, required this.label, required this.selected, required this.onTap});
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = SLColors.of(context);
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Material(
          color: selected ? c.chip : c.card,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: selected ? c.violet : c.line)),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: onTap,
            child: SizedBox(
              height: 76,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, color: selected ? c.chipText : c.soft),
                  const SizedBox(height: 6),
                  Text(label, textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: selected ? c.chipText : c.soft)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
