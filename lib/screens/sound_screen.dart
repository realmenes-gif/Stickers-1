import 'dart:async';
import 'dart:math';

import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:record/record.dart';

import '../media.dart';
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

  EditSpec get s => widget.spec;

  @override
  void initState() {
    super.initState();
    if (s.audioMode == AudioMode.none && s.hasAudio) s.audioMode = AudioMode.video;
    _player.onPlayerComplete.listen((_) {
      if (mounted) setState(() => _playing = false);
    });
  }

  @override
  void dispose() {
    _ampSub?.cancel();
    _ticker?.cancel();
    _previewStop?.cancel();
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
  }

  Future<void> _pickAudio() async {
    final f = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: Media.audioExtensions);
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
    } catch (e) {
      if (mounted) showMessage(context, e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _togglePreview() async {
    if (_playing) return _stopPreview();
    final src = s.audioSource;
    if (src == null) return;
    await _player.setVolume(s.volume.clamp(0.0, 1.0));
    await _player.play(DeviceFileSource(src), position: Duration(milliseconds: (s.audioStart * 1000).round()));
    _previewStop = Timer(const Duration(seconds: 5), _stopPreview);
    setState(() => _playing = true);
  }

  Future<void> _stopPreview() async {
    _previewStop?.cancel();
    await _player.stop();
    if (mounted) setState(() => _playing = false);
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
      appBar: AppBar(title: const StepTitle('Agregar sonido', 'Paso 2 de 3')),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                children: [
                  PillTabs<AudioMode>(items: modes, value: s.audioMode, onChanged: _setMode),
                  const SizedBox(height: 20),
                  _modeBody(c),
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
                      'El sonido se guarda con el sticker y lo podés escuchar en la app. WhatsApp todavía no permite que otras apps le manden stickers con sonido; en cuanto lo habilite, se incluirá.',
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
                Text('Se usa el mismo tramo que recortaste (máximo 5 s).', style: TextStyle(fontSize: 13, color: c.muted)),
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
            if (s.audioSource != null && s.audioDuration > WaLimits.maxSoundSeconds) ...[
              const SizedBox(height: 14),
              Text('Desde ${s.audioStart.toStringAsFixed(1)} s hasta ${(s.audioStart + WaLimits.maxSoundSeconds).toStringAsFixed(1)} s',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              Slider(
                value: s.audioStart,
                min: 0,
                max: s.audioDuration - WaLimits.maxSoundSeconds,
                onChanged: (v) => setState(() => s.audioStart = v),
              ),
            ],
            if (s.audioSource != null) _previewButton(),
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
            if (s.audioSource != null && !_recording) ...[const SizedBox(height: 8), _previewButton()],
          ],
        );
    }
  }

  Widget _previewButton() => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Center(
          child: OutlinedButton.icon(
            onPressed: _togglePreview,
            icon: Icon(_playing ? Icons.stop_rounded : Icons.play_arrow_rounded),
            label: Text(_playing ? 'Detener' : 'Escuchar'),
          ),
        ),
      );
}
