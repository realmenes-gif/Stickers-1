import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:record/record.dart';
import 'package:video_player/video_player.dart';

import '../media.dart';
import '../premium.dart';
import '../theme.dart';
import '../widgets.dart';
import 'export_screen.dart';

class SoundScreen extends StatefulWidget {
  const SoundScreen({super.key, required this.spec});
  final EditSpec spec;

  @override
  State<SoundScreen> createState() => _SoundScreenState();
}

class _SoundScreenState extends State<SoundScreen> {
  final _recorder = AudioRecorder();
  final _player = AudioPlayer();
  StreamSubscription<Amplitude>? _ampSub;
  Timer? _ticker;
  Timer? _previewStop;

  bool _recording = false;
  bool _busy = false;
  bool _playing = false;
  double _elapsed = 0;
  final List<double> _levels = [];
  String? _fileName;

  // Vista previa: el video del sticker y la línea de tiempo con el sonido.
  VideoPlayerController? _video;
  List<double> _wave = const [];
  String? _waveFor;
  bool _waveLoading = false;
  double? _playhead; // segundos desde que empezó la vista previa
  Timer? _headTimer;
  final _clock = Stopwatch();

  // Vista del sticker como va a quedar (recorte, contorno, texto, borde).
  String? _motion;
  bool _motionBusy = false;
  int _motionKey = 0;
  int _motionToken = 0;

  // Sonido ya preparado para la vista previa (se rehace si cambia algo).
  String? _previewAudio;
  String? _previewKey;
  bool _preparing = false;

  EditSpec get s => widget.spec;

  @override
  void initState() {
    super.initState();
    if (s.audioMode == AudioMode.none && s.hasAudio) s.audioMode = AudioMode.video;
    _player.onPlayerComplete.listen((_) {
      if (mounted) _stopPreview();
    });
    if (!s.isImage) {
      final v = VideoPlayerController.file(File(s.source));
      _video = v;
      v.initialize().then((_) async {
        await v.setVolume(0);
        await v.setPlaybackSpeed(s.speed);
        await v.seekTo(_d(s.start));
        await v.play();
        v.addListener(_loopVideo);
        if (mounted) setState(() {});
      });
    }
    // Primero la onda (rápida) y después la vista del sticker (lenta), una tras
    // otra: en teléfonos lentos, hacerlas al mismo tiempo dejaba la onda esperando.
    _loadWave().whenComplete(() {
      if (mounted) _makeMotion();
    });
  }

  Future<void> _makeMotion() async {
    final token = ++_motionToken;
    setState(() => _motionBusy = true);
    final out = await Media.renderMotionPreview(s);
    if (!mounted || token != _motionToken) return;
    setState(() {
      if (out != null) _motion = out;
      _motionBusy = false;
      _motionKey++;
    });
  }

  /// Vuelve a empezar la animación desde el primer cuadro (para que coincida con el sonido).
  void _restartMotion() {
    final m = _motion;
    if (m == null) return;
    FileImage(File(m)).evict();
    setState(() => _motionKey++);
  }

  void _setVideoSpeed(double v) {
    setState(() {
      s.speed = v;
      final maxRaw = WaLimits.maxAnimationSeconds * v;
      if (s.end - s.start > maxRaw) s.end = s.start + maxRaw;
    });
    _video?.setPlaybackSpeed(v);
    _makeMotion();
  }

  void _setAudioSpeed(double v) {
    setState(() {
      s.audioSpeed = v;
      final len = _fileWindowLen;
      if (s.audioStart + len > s.audioDuration) s.audioStart = max(0, s.audioDuration - len);
    });
  }

  Duration _d(double sec) => Duration(milliseconds: (sec * 1000).round());

  void _loopVideo() {
    final v = _video;
    if (v == null || !v.value.isInitialized) return;
    final pos = v.value.position.inMilliseconds / 1000;
    if (pos >= s.end || pos < s.start - 0.3 || v.value.isCompleted) {
      v.seekTo(_d(s.start));
      if (!v.value.isPlaying) v.play();
    }
  }

  /// De dónde sale el sonido y cuánto dura ese archivo completo.
  (String?, double) get _soundFile => switch (s.audioMode) {
        AudioMode.video => (s.source, s.duration),
        AudioMode.file || AudioMode.record => (s.audioSource, s.audioDuration),
        AudioMode.none => (null, 0),
      };

  /// El tramo del archivo de sonido que va en el sticker (en segundos del archivo).
  (double, double) get _soundWindow {
    if (s.audioMode == AudioMode.video) {
      return (s.start, min(s.end, s.start + WaLimits.maxSoundSeconds * s.speed));
    }
    return (s.audioStart, s.audioStart + _fileWindowLen);
  }

  /// Cuánto dura el sonido del sticker (lo que se escucha).
  /// Cuántos segundos del archivo caben en los 5 s del sticker (más si se acelera).
  double get _fileWindowLen => min(WaLimits.maxSoundSeconds * s.audioSpeed, s.audioDuration);

  double get _soundSeconds {
    final (a, b) = _soundWindow;
    return (b - a) / (s.audioMode == AudioMode.video ? s.speed : s.audioSpeed);
  }

  Future<void> _loadWave() async {
    final (file, _) = _soundFile;
    if (file == null) {
      setState(() => _wave = const []);
      return;
    }
    if (file == _waveFor) return;
    setState(() {
      _waveFor = file;
      _waveLoading = true;
    });
    final w = await Media.waveform(file).timeout(const Duration(seconds: 25), onTimeout: () => const <double>[]);
    if (!mounted || _waveFor != file) return;
    setState(() {
      _wave = w;
      _waveLoading = false;
    });
  }

  void _setVideoRange(RangeValues r) {
    var start = r.start, end = r.end;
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

  @override
  void dispose() {
    _ampSub?.cancel();
    _ticker?.cancel();
    _previewStop?.cancel();
    _headTimer?.cancel();
    _video?.removeListener(_loopVideo);
    _video?.dispose();
    _recorder.dispose();
    _player.dispose();
    super.dispose();
  }

  Future<void> _toggleRecord() async {
    if (_recording) return _stopRecord();
    if (!await _recorder.hasPermission()) {
      if (mounted) showMessage(context, 'Necesitamos permiso para usar el micrófono.');
      return;
    }
    await _stopPreview();
    final dir = await Media.workDir();
    final path = '${dir.path}/rec_${randomId()}.m4a';
    await _recorder.start(const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 128000), path: path);
    _levels.clear();
    _elapsed = 0;
    _ampSub = _recorder.onAmplitudeChanged(const Duration(milliseconds: 120)).listen((a) {
      // a.current va de -160 dB (silencio) a 0 dB.
      final v = ((a.current + 50) / 50).clamp(0.05, 1.0);
      setState(() => _levels.add(v.toDouble()));
    });
    final started = DateTime.now();
    _ticker = Timer.periodic(const Duration(milliseconds: 100), (_) {
      final e = DateTime.now().difference(started).inMilliseconds / 1000;
      setState(() => _elapsed = min(e, WaLimits.maxSoundSeconds));
      if (e >= WaLimits.maxSoundSeconds) _stopRecord();
    });
    setState(() => _recording = true);
  }

  Future<void> _stopRecord() async {
    if (!_recording) return;
    _ticker?.cancel();
    await _ampSub?.cancel();
    final path = await _recorder.stop();
    setState(() {
      _recording = false;
      if (path != null) {
        s.audioSource = path;
        s.audioStart = 0;
        s.audioDuration = _elapsed;
        _fileName = null;
      }
    });
    _loadWave();
  }

  Future<void> _pickAudio() async {
    final f = await FilePicker.pickFile(type: FileType.any);
    final path = f?.path;
    if (path == null) return;
    setState(() => _busy = true);
    try {
      final prepared = await Media.prepareAudio(path);
      final dur = await Media.probeDuration(prepared);
      setState(() {
        s.audioSource = prepared;
        s.audioStart = 0;
        s.audioDuration = dur;
        _fileName = f!.name;
      });
      _loadWave();
    } catch (e) {
      if (mounted) showMessage(context, e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Escuchar: el sonido elegido junto con el video del sticker, con una raya
  /// que avanza por la línea de tiempo.
  Future<void> _togglePreview() async {
    if (_playing) return _stopPreview();
    final (file, _) = _soundFile;
    if (file == null || _preparing) return;
    // Se prepara el sonido tal como va a quedar en el sticker (tramo, velocidad,
    // volumen) y se toca con el reproductor de audio: así suena igual en todos
    // los teléfonos, también en los que el video no deja subir el volumen.
    final key = '${s.audioMode}|${s.start}|${s.end}|${s.speed}|${s.audioSource}|${s.audioStart}|${s.audioSpeed}|${s.volume}';
    if (_previewAudio == null || _previewKey != key) {
      setState(() => _preparing = true);
      final out = await Media.renderSoundPreview(s);
      if (!mounted) return;
      setState(() => _preparing = false);
      if (out == null) {
        showMessage(context, 'No se pudo leer el sonido${s.audioMode == AudioMode.video ? ' de este video' : ''}.');
        return;
      }
      _previewAudio = out;
      _previewKey = key;
    }
    final v = _video;
    if (v != null && v.value.isInitialized) {
      await v.setVolume(0);
      await v.seekTo(_d(s.start));
      await v.play();
    }
    await _player.setVolume(1);
    await _player.play(DeviceFileSource(_previewAudio!));
    _restartMotion();
    final secs = _soundSeconds;
    _previewStop = Timer(_d(secs + 0.2), _stopPreview);
    _clock
      ..reset()
      ..start();
    _headTimer = Timer.periodic(const Duration(milliseconds: 40), (_) {
      if (mounted) setState(() => _playhead = min(secs, _clock.elapsedMilliseconds / 1000));
    });
    setState(() {
      _playing = true;
      _playhead = 0;
    });
  }

  /// Revisa paso por paso el camino del sonido y muestra el resultado, para
  /// sacarle captura cuando en algún teléfono no suena.
  Future<void> _diagnose() async {
    final lines = <String>[];
    void add(String l) => lines.add(l);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const AlertDialog(content: Row(children: [CircularProgressIndicator(), SizedBox(width: 16), Text('Revisando el sonido…')])),
    );
    try {
      add('Teléfono: ${Platform.operatingSystemVersion}');
      add('Modo: ${s.audioMode.name}  vol ${s.volume}  vel ${s.speed}/${s.audioSpeed}');
      final (file, secs) = _soundFile;
      add('1. Fuente: ${file == null ? 'ninguna' : '${File(file).existsSync() ? 'existe' : 'NO EXISTE'}, $secs s'}');
      if (file != null) {
        add('   ${await Media.audioInfo(file)}');
        add('   volumen: ${await Media.volumeReport(file)}');
      }
      final prev = await Media.renderSoundPreview(s);
      add('2. Sonido del sticker: ${prev == null ? 'NO SE PUDO HACER' : 'ok'}');
      if (prev != null) {
        add('   ${await Media.audioInfo(prev)}');
        add('   volumen: ${await Media.volumeReport(prev)}');
        final dir = await Media.workDir();
        final wa = await Media.makeWhatsAppSound(prev, dir.path, 'diag');
        add('3. Sonido para WhatsApp: ${wa ?? 'NO SE PUDO HACER'}');
        if (wa != null) {
          add('   ${await Media.audioInfo('${dir.path}/$wa')}');
          add('   volumen: ${await Media.volumeReport('${dir.path}/$wa')}');
        }
        final p = AudioPlayer();
        try {
          await p.setVolume(1);
          await p.play(DeviceFileSource(prev));
          await Future<void>.delayed(const Duration(milliseconds: 1500));
          add('4. Reproductor: ${p.state.name}, va en ${(await p.getCurrentPosition())?.inMilliseconds} ms');
        } catch (e) {
          add('4. Reproductor: error $e');
        } finally {
          await p.dispose();
        }
      }
    } catch (e) {
      add('Error: $e');
    }
    if (!mounted) return;
    Navigator.of(context).pop();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Revisión del sonido'),
        content: SingleChildScrollView(child: SelectableText(lines.join('\n'), style: const TextStyle(fontSize: 12))),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cerrar'))],
      ),
    );
  }

  Future<void> _stopPreview() async {
    _previewStop?.cancel();
    _headTimer?.cancel();
    _clock.stop();
    await _player.stop();
    await _video?.setVolume(0);
    if (mounted) {
      setState(() {
        _playing = false;
        _playhead = null;
      });
    }
  }

  void _setMode(AudioMode m) {
    if (_recording) return;
    _stopPreview();
    setState(() {
      s.audioMode = m;
      if (m == AudioMode.file || m == AudioMode.record) {
        s.audioSource = null;
        _fileName = null;
      }
    });
    _loadWave();
  }

  bool get _canContinue =>
      !_recording && !_busy && (s.audioMode == AudioMode.none || s.audioMode == AudioMode.video || s.audioSource != null);

  @override
  Widget build(BuildContext context) {
    final c = SLColors.of(context);
    final modes = <(AudioMode, String)>[
      (AudioMode.none, 'Sin sonido'),
      if (s.hasAudio) (AudioMode.video, 'Del video'),
      (AudioMode.file, 'Archivo'),
      (AudioMode.record, 'Grabar'),
    ];

    return Scaffold(
      appBar: AppBar(
        title: const StepTitle('Agregar sonido', 'Paso 2 de 3'),
        actions: [
          if (Premium.personalBuild || Premium.testBuild)
            IconButton(
              tooltip: 'Revisar el sonido',
              icon: const Icon(Icons.troubleshoot_rounded),
              onPressed: _diagnose,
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
                  _stickerPreview(c),
                  const SizedBox(height: 14),
                  PillTabs<AudioMode>(items: modes, value: s.audioMode, onChanged: _setMode),
                  const SizedBox(height: 16),
                  _modeBody(c),
                  if (s.audioMode != AudioMode.none) ...[
                    const SizedBox(height: 16),
                    _timeline(c),
                  ],
                  if (s.audioMode != AudioMode.none) ...[
                    const SizedBox(height: 20),
                    SectionCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(children: [
                            const Text('Volumen', style: TextStyle(fontWeight: FontWeight.w600)),
                            const Spacer(),
                            Text('${(s.volume * 100).round()}%', style: TextStyle(color: c.accentText, fontWeight: FontWeight.w600)),
                          ]),
                          Slider(value: s.volume, min: 0, max: 2, divisions: 20, onChanged: (v) => setState(() => s.volume = v)),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Repetir en bucle con la animación', style: TextStyle(fontSize: 14)),
                            value: s.loopAudio,
                            onChanged: (v) => setState(() => s.loopAudio = v),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'En WhatsApp el sonido suena cuando tocan el sticker (hace falta WhatsApp actualizado; en versiones viejas el sticker llega sin sonido).',
                      style: TextStyle(fontSize: 12, color: c.muted, height: 1.4),
                    ),
                  ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: FilledButton.icon(
                iconAlignment: IconAlignment.end,
                icon: const Icon(Icons.arrow_forward_rounded),
                label: const Text('Siguiente: guardar'),
                onPressed: _canContinue
                    ? () {
                        _stopPreview();
                        Navigator.of(context).push(MaterialPageRoute(builder: (_) => ExportScreen(spec: s)));
                      }
                    : null,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _modeBody(SLColors c) {
    switch (s.audioMode) {
      case AudioMode.none:
        return SectionCard(child: Text('El sticker va sin sonido.', style: TextStyle(color: c.muted)));
      case AudioMode.video:
        return SectionCard(
          child: Row(children: [
            Icon(Icons.videocam_outlined, color: c.accentText),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Audio original del video', style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text('Suena el mismo tramo del video (máximo 5 s). Movés el recorte abajo.', style: TextStyle(fontSize: 13, color: c.muted)),
              ]),
            ),
          ]),
        );
      case AudioMode.file:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(96), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20))),
              onPressed: _busy ? null : _pickAudio,
              icon: _busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)) : Icon(Icons.upload_rounded, color: c.violet),
              label: Text(_fileName ?? 'Elegir audio del teléfono'),
            ),
            const SizedBox(height: 10),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final f in ['MP3', 'WAV', 'M4A', 'AAC', 'OGG', 'OPUS', 'FLAC', 'AMR', 'WMA', 'AIFF'])
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(color: c.card, border: Border.all(color: c.line), borderRadius: BorderRadius.circular(999)),
                  child: Text(f, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.soft)),
                ),
            ]),
          ],
        );
      case AudioMode.record:
        final bars = _levels.length > 28 ? _levels.sublist(_levels.length - 28) : _levels;
        return Column(
          children: [
            SizedBox(
              height: 72,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < 28; i++)
                    Container(
                      width: 6,
                      height: i < bars.length ? 8 + bars[i] * 62 : 8,
                      margin: const EdgeInsets.symmetric(horizontal: 1.5),
                      decoration: BoxDecoration(color: i < bars.length ? recordRed : c.line, borderRadius: BorderRadius.circular(3)),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Text.rich(TextSpan(children: [
              TextSpan(text: '0:0${_elapsed.floor()} ', style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w700)),
              TextSpan(text: '/ 0:05', style: TextStyle(fontSize: 20, color: c.muted)),
            ])),
            const SizedBox(height: 14),
            Semantics(
              button: true,
              label: _recording ? 'Detener grabación' : 'Grabar',
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: _toggleRecord,
                child: Container(
                  width: 96,
                  height: 96,
                  decoration: BoxDecoration(
                    color: recordRed,
                    shape: BoxShape.circle,
                    border: Border.all(color: recordRed.withValues(alpha: 0.25), width: 6),
                  ),
                  child: Center(
                    child: _recording
                        ? Container(width: 28, height: 28, decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(6)))
                        : const Icon(Icons.mic_rounded, color: Colors.white, size: 38),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              _recording ? 'Grabando… se detiene sola a los 5 s' : (s.audioSource == null ? 'Tocá para grabar (máximo 5 s)' : 'Grabación lista. Tocá para grabar de nuevo.'),
              style: TextStyle(fontSize: 13, color: c.muted),
            ),
          ],
        );
    }
  }

  String _fmt(double sec) {
    final m = sec ~/ 60;
    final r = sec - m * 60;
    return '$m:${r.toStringAsFixed(1).padLeft(4, '0')}';
  }

  /// El video (o la foto) del sticker arriba, para ver qué se va a escuchar.
  Widget _stickerPreview(SLColors c) {
    final v = _video;
    final m = _motion;
    Widget child;
    if (m != null) {
      child = Checkerboard(
        dark: true,
        radius: 0,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Image.file(File(m), key: ValueKey(_motionKey), fit: BoxFit.contain, gaplessPlayback: true),
        ),
      );
    } else if (s.isImage) {
      child = Image.file(File(s.renderSource ?? s.source), fit: BoxFit.contain);
    } else if (v != null && v.value.isInitialized) {
      child = FittedBox(fit: BoxFit.contain, child: SizedBox(width: v.value.size.width, height: v.value.size.height, child: VideoPlayer(v)));
    } else {
      child = const SizedBox();
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: SizedBox(
        height: 220,
        child: Stack(fit: StackFit.expand, children: [
          ColoredBox(color: Colors.black, child: m != null ? child : Center(child: child)),
          if (_motionBusy)
            Positioned(
              left: 10,
              bottom: 10,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(12)),
                child: const Row(mainAxisSize: MainAxisSize.min, children: [
                  SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)),
                  SizedBox(width: 8),
                  Text('Preparando la vista del sticker…', style: TextStyle(color: Colors.white, fontSize: 12)),
                ]),
              ),
            ),
        ]),
      ),
    );
  }

  /// Video y sonido en el mismo lugar: arriba el tramo del video, abajo la forma
  /// de onda con el pedazo de sonido que va en el sticker resaltado.
  Widget _timeline(SLColors c) {
    final (file, fileSecs) = _soundFile;
    final (a, b) = _soundWindow;
    final canDrag = s.audioMode != AudioMode.video && s.audioSource != null && s.audioDuration > _fileWindowLen + 0.05;
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!s.isImage) ...[
            Row(children: [
              Icon(Icons.movie_outlined, size: 18, color: c.violet),
              const SizedBox(width: 6),
              const Text('Video', style: TextStyle(fontWeight: FontWeight.w600)),
              const Spacer(),
              Text('${_fmt(s.start)} – ${_fmt(s.end)} · ', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              Text('${s.clipSeconds.toStringAsFixed(1)} s', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: c.accentText)),
            ]),
            RangeSlider(
              values: RangeValues(s.start, s.end),
              min: 0,
              max: max(s.duration, 0.5),
              onChanged: _playing ? null : _setVideoRange,
              onChangeEnd: (_) {
                _video?.seekTo(_d(s.start));
                _makeMotion();
              },
            ),
            Text('Velocidad del video', style: TextStyle(fontSize: 13, color: c.muted)),
            const SizedBox(height: 6),
            PillTabs<double>(
              items: const [(0.5, '0.5×'), (1.0, '1×'), (1.5, '1.5×'), (2.0, '2×')],
              value: s.speed,
              onChanged: _playing ? (_) {} : _setVideoSpeed,
            ),
            const SizedBox(height: 14),
          ],
          Row(children: [
            Icon(Icons.graphic_eq_rounded, size: 18, color: c.violet),
            const SizedBox(width: 6),
            const Text('Sonido', style: TextStyle(fontWeight: FontWeight.w600)),
            const Spacer(),
            if (file != null) ...[
              Text('${_fmt(a)} – ${_fmt(b)} · ', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              Text('${_soundSeconds.toStringAsFixed(1)} s', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: c.accentText)),
            ],
          ]),
          const SizedBox(height: 8),
          if (file == null)
            Text(s.audioMode == AudioMode.record ? 'Grabá un sonido para verlo aquí.' : 'Elegí un audio para verlo aquí.',
                style: TextStyle(fontSize: 13, color: c.muted))
          else
            LayoutBuilder(builder: (context, box) {
              final w = box.maxWidth;
              final total = max(fileSecs, 0.1);
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragUpdate: canDrag && !_playing
                    ? (d) => setState(() {
                          final len = _fileWindowLen;
                          s.audioStart = (s.audioStart + d.delta.dx / w * total).clamp(0.0, s.audioDuration - len);
                        })
                    : null,
                onTapDown: canDrag && !_playing
                    ? (d) => setState(() {
                          final len = _fileWindowLen;
                          s.audioStart = (d.localPosition.dx / w * total - len / 2).clamp(0.0, s.audioDuration - len);
                        })
                    : null,
                child: SizedBox(
                  height: 64,
                  width: w,
                  child: _waveLoading
                      ? const Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)))
                      : _wave.isEmpty
                      ? Center(child: Text('No se pudo dibujar la onda, pero podés escucharlo abajo.', style: TextStyle(fontSize: 12, color: c.muted)))
                      : CustomPaint(
                          painter: _WavePainter(
                            wave: _wave,
                            from: a / total,
                            to: b / total,
                            // la raya avanza en segundos del archivo
                            head: _playhead == null
                                ? null
                                : (a + _playhead! * (s.audioMode == AudioMode.video ? s.speed : s.audioSpeed)) / total,
                            on: c.violet,
                            off: c.line,
                            window: c.violet.withValues(alpha: 0.14),
                            headColor: recordRed,
                          ),
                        ),
                ),
              );
            }),
          const SizedBox(height: 6),
          Text(
            s.audioMode == AudioMode.video
                ? 'Lo resaltado es lo que se escucha: sigue al recorte del video.'
                : canDrag
                    ? 'Arrastrá sobre la onda para elegir qué parte se escucha (5 s).'
                    : 'Lo resaltado es lo que se escucha.',
            style: TextStyle(fontSize: 12, color: c.muted),
          ),
          if (file != null && s.audioMode != AudioMode.video) ...[
            const SizedBox(height: 10),
            Text('Velocidad del sonido', style: TextStyle(fontSize: 13, color: c.muted)),
            const SizedBox(height: 6),
            PillTabs<double>(
              items: const [(0.5, '0.5×'), (0.75, '0.75×'), (1.0, '1×'), (1.5, '1.5×'), (2.0, '2×')],
              value: s.audioSpeed,
              onChanged: _playing ? (_) {} : _setAudioSpeed,
            ),
          ],
          if (file != null && s.audioMode == AudioMode.video && !s.isImage) ...[
            const SizedBox(height: 4),
            Text('El sonido del video va a la misma velocidad que el video.', style: TextStyle(fontSize: 12, color: c.muted)),
          ],
          if (file != null) ...[
            const SizedBox(height: 8),
            Center(
              child: OutlinedButton.icon(
                onPressed: _recording || _preparing ? null : _togglePreview,
                icon: _preparing
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : Icon(_playing ? Icons.stop_rounded : Icons.play_arrow_rounded),
                label: Text(_playing ? 'Detener' : (s.isImage ? 'Escuchar' : 'Ver con el sonido')),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _WavePainter extends CustomPainter {
  _WavePainter({
    required this.wave,
    required this.from,
    required this.to,
    required this.head,
    required this.on,
    required this.off,
    required this.window,
    required this.headColor,
  });
  final List<double> wave;
  final double from, to;
  final double? head;
  final Color on, off, window, headColor;

  @override
  void paint(Canvas canvas, Size size) {
    final x0 = from.clamp(0.0, 1.0) * size.width, x1 = to.clamp(0.0, 1.0) * size.width;
    canvas.drawRRect(RRect.fromLTRBR(x0, 0, x1, size.height, const Radius.circular(8)), Paint()..color = window);
    final n = wave.isEmpty ? 60 : wave.length;
    final step = size.width / n;
    final bar = Paint()..strokeCap = StrokeCap.round;
    bar.strokeWidth = max(1.5, step * 0.6);
    for (var i = 0; i < n; i++) {
      final x = (i + 0.5) * step;
      final v = wave.isEmpty ? 0.08 : max(0.06, wave[i]);
      final h = v * (size.height - 8);
      bar.color = (x >= x0 && x <= x1) ? on : off;
      canvas.drawLine(Offset(x, size.height / 2 - h / 2), Offset(x, size.height / 2 + h / 2), bar);
    }
    final edge = Paint()
      ..color = on
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(x0, 2), Offset(x0, size.height - 2), edge);
    canvas.drawLine(Offset(x1, 2), Offset(x1, size.height - 2), edge);
    if (head != null) {
      final hx = head!.clamp(0.0, 1.0) * size.width;
      canvas.drawLine(Offset(hx, 0), Offset(hx, size.height), Paint()
        ..color = headColor
        ..strokeWidth = 2.5);
    }
  }

  @override
  bool shouldRepaint(_WavePainter o) =>
      o.wave != wave || o.from != from || o.to != to || o.head != head || o.on != on || o.off != off;
}
