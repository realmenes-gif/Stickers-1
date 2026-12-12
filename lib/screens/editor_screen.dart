import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../background.dart';
import '../crop_overlay.dart';
import '../media.dart';
import '../premium.dart';
import '../refine.dart';
import 'premium_screen.dart';
import '../theme.dart';
import '../widgets.dart';
import 'sound_screen.dart';

enum _Tool { crop, background, text, border, speed }

class EditorScreen extends StatefulWidget {
  const EditorScreen({super.key, required this.spec});
  final EditSpec spec;

  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen> {
  VideoPlayerController? _video;
  _Tool _tool = _Tool.crop;
  late final TextEditingController _text = TextEditingController(text: widget.spec.text);

  // Contorno (quitar fondo)
  ui.Image? _maskBase;
  bool _detecting = false;
  bool _brushAdd = true;
  bool _lasso = false;
  double _radius = 0.04;

  // Borde: vista previa real (un cuadro hecho con FFmpeg)
  String? _previewPath;
  bool _previewing = false;
  Timer? _previewTimer;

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
    _previewTimer?.cancel();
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

  Size get _mediaSize {
    if (s.width > 0 && s.height > 0) return Size(s.width.toDouble(), s.height.toDouble());
    final v = _video;
    if (v != null && v.value.isInitialized && v.value.size.width > 0) return v.value.size;
    return const Size(1, 1);
  }

  /// Cambia la forma del recorte y propone un recorte centrado que tenga sentido.
  void _setShape(CropShape shape) {
    if (shape == CropShape.free) {
      _openContour();
      return;
    }
    final m = _mediaSize;
    setState(() {
      s.cropShape = shape;
      switch (shape) {
        case CropShape.none:
          s.cropX = 0;
          s.cropY = 0;
          s.cropW = 1;
          s.cropH = 1;
        case CropShape.square:
        case CropShape.circle:
          final side = min(m.width, m.height) * 0.9;
          s.cropW = side / m.width;
          s.cropH = side / m.height;
          s.cropX = (1 - s.cropW) / 2;
          s.cropY = (1 - s.cropH) / 2;
        case CropShape.rect:
          s.cropW = 0.8;
          s.cropH = 0.8;
          s.cropX = 0.1;
          s.cropY = 0.1;
        case CropShape.free:
          break;
      }
    });
  }

  /// Abre el contorno: la primera vez lo detecta solo; después se ajusta a mano.
  void _openContour() {
    _video?.pause();
    _video?.seekTo(_d(s.start));
    setState(() {
      _tool = _Tool.background;
      s.cropShape = CropShape.free;
    });
    if (s.maskBase == null && s.maskStrokes.isEmpty && Premium.instance.canRemoveBackground) _autoDetect();
  }

  /// En el segundo paquete gratis, quitar el fondo automático es Premium.
  Future<bool> _allowAuto() async {
    if (Premium.instance.canRemoveBackground) return true;
    return askForPremium(context,
        'Quitar el fondo automático es Premium a partir del segundo paquete. El pincel y el lazo siguen siendo gratis.');
  }

  Future<void> _autoDetect() async {
    if (!await _allowAuto() || !mounted) return;
    setState(() => _detecting = true);
    try {
      final frame = await Media.frameForDetection(s);
      if (frame == null) throw MediaException('No se pudo tomar el cuadro para detectar el contorno.');
      // 1) Detector del teléfono (bueno con personas y objetos sueltos).
      // 2) Si falla o agarra casi toda la imagen, GrabCut desde el centro
      //    (bueno con logos o dibujos sobre un fondo, como un escudo en una camiseta).
      String? cut;
      try {
        cut = await BackgroundRemover.cutout(frame);
        if (await MarkRefiner.coverage(cut) > 0.8) cut = null;
      } on MediaException catch (e) {
        if (e.message.contains('descargando')) rethrow;
        cut = null;
      }
      cut ??= await MarkRefiner.auto(s, frame);
      final img = await loadUiImage(cut);
      if (!mounted) return;
      setState(() {
        s.maskBase = cut;
        s.maskStrokes.clear();
        _maskBase = img;
      });
    } catch (e) {
      if (mounted) showMessage(context, e.toString());
    } finally {
      if (mounted) setState(() => _detecting = false);
    }
  }

  void _selectTool(_Tool t) {
    if (t == _Tool.background) {
      _openContour();
      return;
    }
    if (_tool == _Tool.background) _video?.play();
    setState(() => _tool = t);
    if (t == _Tool.border) _schedulePreview(immediate: true);
  }

  void _schedulePreview({bool immediate = false}) {
    _previewTimer?.cancel();
    _previewTimer = Timer(Duration(milliseconds: immediate ? 0 : 250), _renderPreview);
  }

  bool _previewAgain = false;

  Future<void> _renderPreview() async {
    if (!mounted) return;
    if (_previewing) {
      _previewAgain = true; // hay uno en curso: se repite al terminar con lo último
      return;
    }
    setState(() => _previewing = true);
    try {
      final p = await Media.renderPreview(s);
      if (mounted) setState(() => _previewPath = p);
    } catch (e) {
      if (mounted) showMessage(context, e.toString());
    } finally {
      if (mounted) setState(() => _previewing = false);
      if (_previewAgain && mounted) {
        _previewAgain = false;
        _renderPreview();
      }
    }
  }

  /// «Mejorar con lo marcado»: GrabCut con lo que se marcó; busca el borde exacto.
  Future<void> _refine() async {
    if (!await _allowAuto() || !mounted) return;
    if (!s.maskStrokes.any((st) => st.add) && s.maskBase == null) {
      showMessage(context, 'Primero marcá con «Agregar» lo que querés dejar.');
      return;
    }
    setState(() => _detecting = true);
    try {
      final frame = await Media.frameForDetection(s);
      if (frame == null) throw MediaException('No se pudo tomar el cuadro para mejorar el contorno.');
      final placed = await MarkRefiner.refine(s, frame);
      final img = await loadUiImage(placed);
      if (!mounted) return;
      setState(() {
        s.maskBase = placed;
        s.maskStrokes.clear();
        _maskBase = img;
      });
    } catch (e) {
      if (mounted) showMessage(context, e.toString());
    } finally {
      if (mounted) setState(() => _detecting = false);
    }
  }

  Widget _preview(VideoPlayerController? v, double side) {
    final m = _mediaSize;
    final scale = min(side / m.width, side / m.height);
    final mediaRect = Rect.fromCenter(center: Offset(side / 2, side / 2), width: m.width * scale, height: m.height * scale);

    Widget media;
    if (s.isImage) {
      media = Image.file(File(s.source), fit: BoxFit.fill);
    } else if (v != null && v.value.isInitialized) {
      media = VideoPlayer(v);
    } else {
      media = const Center(child: CircularProgressIndicator());
    }

    // En «Borde» se ve el sticker real (con el borde), hecho igual que el final.
    if (_tool == _Tool.border) {
      return Checkerboard(
        dark: true,
        child: Stack(fit: StackFit.expand, children: [
          if (_previewPath != null)
            Image.file(File(_previewPath!), fit: BoxFit.contain, gaplessPlayback: true)
          else
            Positioned.fromRect(rect: mediaRect, child: media),
          if (_previewing)
            const Positioned(
              right: 12,
              bottom: 12,
              child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
            ),
        ]),
      );
    }

    final cropping = s.cropShape != CropShape.none && s.cropShape != CropShape.free;
    final contour = s.cropShape == CropShape.free;
    return Checkerboard(
      child: Stack(
        children: [
          Positioned.fromRect(rect: mediaRect, child: media),
          if (cropping)
            Positioned.fill(
              child: CropOverlay(
                mediaRect: mediaRect,
                crop: Rect.fromLTWH(s.cropX, s.cropY, s.cropW, s.cropH),
                keepSquare: s.cropShape != CropShape.rect,
                circle: s.cropShape == CropShape.circle,
                onChanged: (r) => setState(() {
                  s.cropX = r.left;
                  s.cropY = r.top;
                  s.cropW = r.width;
                  s.cropH = r.height;
                }),
              ),
            ),
          if (contour)
            Positioned.fill(
              child: IgnorePointer(
                ignoring: _tool != _Tool.background,
                child: MaskOverlay(
                  mediaRect: mediaRect,
                  base: _maskBase,
                  strokes: s.maskStrokes,
                  add: _brushAdd,
                  lasso: _lasso,
                  radius: _radius,
                  onStroke: (st) => setState(() => s.maskStrokes.add(st)),
                ),
              ),
            ),
          if (_detecting)
            const Positioned.fill(child: ColoredBox(color: Color(0x66000000), child: Center(child: CircularProgressIndicator()))),
          if (s.text.trim().isNotEmpty)
            IgnorePointer(
              child: Align(
                alignment: const Alignment(0, 0.85),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    s.text,
                    textAlign: TextAlign.center,
                    maxLines: 3,
                    style: TextStyle(
                      fontSize: side * 0.07,
                      fontWeight: FontWeight.w900,
                      color: s.textColor,
                      shadows: const [Shadow(blurRadius: 4, color: Colors.black54)],
                    ),
                  ),
                ),
              ),
            ),
          Positioned(
            top: 10,
            left: 10,
            child: IgnorePointer(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(color: ink, borderRadius: BorderRadius.circular(999)),
                child: const Text('512 × 512', style: TextStyle(fontSize: 12, color: Colors.white, fontWeight: FontWeight.w600)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = SLColors.of(context);
    final v = _video;
    final ext = s.isImage ? 'Imagen' : 'Video';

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
            // La vista previa queda fija arriba para poder arrastrar el recorte sin mover la pantalla.
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
              child: LayoutBuilder(builder: (context, box) {
                final side = min(box.maxWidth, MediaQuery.sizeOf(context).height * 0.42);
                return Center(child: SizedBox(width: side, height: side, child: _preview(v, side)));
              }),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                children: [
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
                      _ToolButton(icon: Icons.crop_rounded, label: 'Recortar', selected: _tool == _Tool.crop, onTap: () => _selectTool(_Tool.crop)),
                      _ToolButton(icon: Icons.auto_fix_high_outlined, label: 'Contorno', selected: _tool == _Tool.background, onTap: () => _selectTool(_Tool.background)),
                      _ToolButton(icon: Icons.title_rounded, label: 'Texto', selected: _tool == _Tool.text, onTap: () => _selectTool(_Tool.text)),
                      _ToolButton(icon: Icons.border_outer_rounded, label: 'Borde', selected: _tool == _Tool.border, onTap: () => _selectTool(_Tool.border)),
                      if (!s.isImage)
                        _ToolButton(icon: Icons.speed_rounded, label: 'Velocidad', selected: _tool == _Tool.speed, onTap: () => _selectTool(_Tool.speed)),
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
      case _Tool.crop:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (shape, label) in const [
                  (CropShape.none, 'Original'),
                  (CropShape.square, 'Cuadrado'),
                  (CropShape.rect, 'Rectángulo'),
                  (CropShape.circle, 'Círculo'),
                  (CropShape.free, 'Contorno'),
                ])
                  ChoiceChip(
                    label: Text(label),
                    selected: s.cropShape == shape,
                    showCheckmark: false,
                    onSelected: (_) => _setShape(shape),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              switch (s.cropShape) {
                CropShape.none => 'Se usa completo, con fondo transparente alrededor.',
                CropShape.free => 'Recorta solo la silueta y deja el fondo transparente. Ajustalo en «Contorno».',
                _ => 'Arrastrá el recuadro para moverlo y las esquinas para cambiar el tamaño.',
              },
              style: TextStyle(fontSize: 12, color: c.muted),
            ),
          ],
        );
      case _Tool.background:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (s.maskStrokes.any((st) => st.add)) ...[
              FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                onPressed: _detecting ? null : _refine,
                icon: const Icon(Icons.auto_fix_high_rounded),
                label: const Text('Mejorar con lo marcado'),
              ),
              const SizedBox(height: 8),
            ],
            OutlinedButton.icon(
              onPressed: _detecting ? null : _autoDetect,
              icon: const Icon(Icons.auto_awesome_rounded),
              label: Text(s.maskBase == null ? 'Detectar automático' : 'Detectar de nuevo (todo)'),
            ),
            const SizedBox(height: 6),
            Text(
              '¿Agarró de más? Marcá encima, con pincel o lazo, lo que querés y tocá «Mejorar con lo marcado»: busca el borde exacto solo ahí.',
              style: TextStyle(fontSize: 12, color: c.muted, height: 1.4),
            ),
            const SizedBox(height: 12),
            PillTabs<bool>(
              items: const [(true, 'Agregar'), (false, 'Quitar')],
              value: _brushAdd,
              onChanged: (v) => setState(() => _brushAdd = v),
            ),
            const SizedBox(height: 8),
            PillTabs<bool>(
              items: const [(false, 'Pincel'), (true, 'Lazo')],
              value: _lasso,
              onChanged: (v) => setState(() => _lasso = v),
            ),
            if (!_lasso) ...[
              const SizedBox(height: 8),
              Row(children: [
                Text('Tamaño', style: TextStyle(fontSize: 13, color: c.muted)),
                Expanded(
                  child: Slider(value: _radius, min: 0.01, max: 0.12, onChanged: (v) => setState(() => _radius = v)),
                ),
              ]),
            ],
            const SizedBox(height: 4),
            Row(children: [
              Expanded(
                child: TextButton.icon(
                  onPressed: s.maskStrokes.isEmpty ? null : () => setState(() => s.maskStrokes.removeLast()),
                  icon: const Icon(Icons.undo_rounded),
                  label: const Text('Deshacer'),
                ),
              ),
              Expanded(
                child: TextButton.icon(
                  onPressed: (s.maskStrokes.isEmpty && s.maskBase == null)
                      ? null
                      : () => setState(() {
                            s.maskStrokes.clear();
                            s.maskBase = null;
                            _maskBase = null;
                          }),
                  icon: const Icon(Icons.delete_sweep_outlined),
                  label: const Text('Borrar todo'),
                ),
              ),
            ]),
            Text(
              _lasso
                  ? 'Con el lazo, rodeá con el dedo una zona para ${_brushAdd ? 'agregarla' : 'quitarla'}.'
                  : 'Pasá el dedo para ${_brushAdd ? 'agregar' : 'quitar'}. Lo oscuro es lo que se va a quitar.',
              style: TextStyle(fontSize: 12, color: c.muted),
            ),
            if (!s.isImage) ...[
              const SizedBox(height: 6),
              Text(
                'En videos el contorno se detecta en el primer cuadro del recorte y queda fijo: funciona mejor si lo que querés dejar no se mueve mucho.',
                style: TextStyle(fontSize: 12, color: c.muted, height: 1.4),
              ),
            ],
          ],
        );
      case _Tool.border:
        const borderColors = [Colors.white, Colors.black, lime, Color(0xFFE53935), Color(0xFF1E88E5), Color(0xFFFFD600), Color(0xFFFF4FA3), Color(0xFF9B87F5), Color(0xFF00E5FF)];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Estilo', style: TextStyle(fontSize: 13, color: c.muted)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final (style, label) in const [
                (OutlineStyle.none, 'Sin borde'),
                (OutlineStyle.solid, 'Sólido'),
                (OutlineStyle.double, 'Doble'),
                (OutlineStyle.glow, 'Brillo'),
                (OutlineStyle.shadow, 'Sombra'),
              ])
                ChoiceChip(
                  label: Text(label),
                  selected: s.borderStyle == style,
                  showCheckmark: false,
                  onSelected: (_) {
                    setState(() {
                      s.borderStyle = style;
                      if (style == OutlineStyle.shadow && s.borderColor == Colors.white) s.borderColor = Colors.black;
                    });
                    _schedulePreview();
                  },
                ),
            ]),
            if (s.borderCanBeInside) ...[
              const SizedBox(height: 14),
              PillTabs<bool>(
                items: const [(false, 'Por fuera'), (true, 'Por dentro')],
                value: s.borderInside,
                onChanged: (v) {
                  setState(() => s.borderInside = v);
                  _schedulePreview();
                },
              ),
              const SizedBox(height: 6),
              Text(
                s.borderInside
                    ? 'La imagen queda del mismo tamaño y el borde se pinta sobre la orilla.'
                    : 'El borde va alrededor y no tapa nada; la imagen se achica un poco para que quepa.',
                style: TextStyle(fontSize: 12, color: c.muted),
              ),
            ],
            if (s.borderStyle != OutlineStyle.none) ...[
              const SizedBox(height: 14),
              Text('Color', style: TextStyle(fontSize: 13, color: c.muted)),
              const SizedBox(height: 6),
              Wrap(spacing: 10, runSpacing: 10, children: [
                for (final col in borderColors)
                  Semantics(
                    label: 'Color del borde',
                    selected: s.borderColor == col,
                    button: true,
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () {
                        setState(() => s.borderColor = col);
                        _schedulePreview();
                      },
                      child: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: col,
                          shape: BoxShape.circle,
                          border: Border.all(color: s.borderColor == col ? c.violet : c.line, width: s.borderColor == col ? 3 : 1),
                        ),
                      ),
                    ),
                  ),
              ]),
              const SizedBox(height: 10),
              Row(children: [
                Text('Grosor', style: TextStyle(fontSize: 13, color: c.muted)),
                Expanded(
                  child: Slider(
                    value: s.borderWidth,
                    min: 3,
                    max: 30,
                    onChanged: (v) {
                      setState(() => s.borderWidth = v);
                      _schedulePreview();
                    },
                  ),
                ),
                Text('${s.borderWidth.round()}', style: const TextStyle(fontWeight: FontWeight.w600)),
              ]),
            ],
            const SizedBox(height: 8),
            Text('Arriba se ve el sticker con el borde, sobre fondo oscuro como en el chat.', style: TextStyle(fontSize: 12, color: c.muted)),
          ],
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
