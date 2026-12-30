// Prueba en un teléfono Android de verdad (emulador sin servicios de Google,
// como un Huawei): un video con sonido tiene que mostrar la onda y poder
// escucharse en la pantalla de sonido.
import 'dart:io';

import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:stickerlab/media.dart';
import 'package:stickerlab/screens/sound_screen.dart';
import 'package:stickerlab/theme.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late EditSpec spec;
  String? previewAudio;

  setUpAll(() async {
    final dir = await Media.workDir();
    final raw = '${dir.path}/prueba_con_sonido.mp4';
    final session = await FFmpegKit.executeWithArguments([
      '-y', '-f', 'lavfi', '-i', 'testsrc=size=480x640:rate=24:duration=8',
      '-f', 'lavfi', '-i', 'sine=frequency=440:duration=8',
      '-shortest', '-c:v', 'libx264', '-pix_fmt', 'yuv420p', '-c:a', 'aac', raw,
    ]);
    final rc = await session.getReturnCode();
    debugPrint('Video de prueba: ${ReturnCode.isSuccess(rc)} ${await session.getOutput()}');
    expect(ReturnCode.isSuccess(rc), isTrue, reason: 'no se pudo crear el video de prueba');
    spec = await Media.prepareSource(raw);
    debugPrint('Fuente: ${spec.source} duración=${spec.duration} conSonido=${spec.hasAudio}');
  });

  test('el video preparado conserva el sonido', () async {
    expect(spec.hasAudio, isTrue);
    expect(File(spec.source).existsSync(), isTrue);
  });

  test('la onda se puede leer', () async {
    final sw = Stopwatch()..start();
    final w = await Media.waveform(spec.source);
    debugPrint('Onda: ${w.length} barras en ${sw.elapsedMilliseconds} ms, máx=${w.isEmpty ? 0 : w.reduce((a, b) => a > b ? a : b)}');
    expect(w, isNotEmpty);
  });

  test('el sonido de la vista previa se prepara', () async {
    spec
      ..audioMode = AudioMode.video
      ..start = 1
      ..end = 4;
    final sw = Stopwatch()..start();
    final out = await Media.renderSoundPreview(spec);
    debugPrint('Sonido de vista previa: $out en ${sw.elapsedMilliseconds} ms');
    expect(out, isNotNull);
    final secs = await Media.probeDuration(out!);
    debugPrint('Dura $secs s');
    expect(secs, greaterThan(1));
    previewAudio = out;
  });

  test('el sonido para WhatsApp se crea y es válido', () async {
    final dir = await Media.workDir();
    final name = await Media.makeWhatsAppSound(previewAudio!, dir.path, 'prueba');
    debugPrint('Sonido WhatsApp: $name');
    expect(name, isNotNull);
    final info = await FFprobeKit.getMediaInformation('${dir.path}/$name');
    final mi = info.getMediaInformation();
    final st = mi?.getStreams() ?? [];
    debugPrint('WhatsApp: formato=${mi?.getFormat()} dur=${mi?.getDuration()} bytes=${File('${dir.path}/$name').lengthSync()} '
        'códec=${st.map((e) => '${e.getCodec()} ${e.getSampleRate()}Hz ${e.getChannelLayout()}').join(', ')}');
    // Que no salga en silencio: volumen medio del archivo.
    final vol = await FFmpegKit.executeWithArguments(['-i', '${dir.path}/$name', '-af', 'volumedetect', '-f', 'null', '-']);
    final log = await vol.getOutput() ?? '';
    final mean = RegExp(r'mean_volume: (-?[\d.]+) dB').firstMatch(log)?.group(1);
    debugPrint('Volumen medio del sonido de WhatsApp: $mean dB');
    expect(double.parse(mean!), greaterThan(-50));
  });

  test('el reproductor de audio avanza al tocar el sonido', () async {
    final p = AudioPlayer();
    final positions = <Duration>[];
    final sub = p.onPositionChanged.listen(positions.add);
    await p.setVolume(1);
    await p.play(DeviceFileSource(previewAudio!));
    await Future<void>.delayed(const Duration(seconds: 2));
    final state = p.state;
    final pos = await p.getCurrentPosition();
    debugPrint('Reproductor: estado=$state posición=$pos eventos=${positions.length}');
    await sub.cancel();
    await p.dispose();
    expect(pos, isNotNull);
    expect(pos!.inMilliseconds, greaterThan(500));
  });

  testWidgets('la pantalla de sonido muestra la onda y suena', (tester) async {
    spec
      ..audioMode = AudioMode.video
      ..start = 0
      ..end = 5;
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: SoundScreen(spec: spec)));
    // Espera a que termine de leer la onda (máx. 40 s).
    var loaded = false;
    for (var i = 0; i < 80; i++) {
      await tester.pump(const Duration(milliseconds: 500));
      final spinners = find.byWidgetPredicate((w) => w is CircularProgressIndicator && w.strokeWidth == 2 && w.color == null);
      if (find.textContaining('No se pudo dibujar la onda').evaluate().isNotEmpty) break;
      if (i > 4 && spinners.evaluate().isEmpty) {
        loaded = true;
        break;
      }
    }
    expect(find.textContaining('No se pudo dibujar la onda'), findsNothing);
    expect(loaded, isTrue, reason: 'la onda se quedó cargando');

    // El botón puede quedar detrás de «Siguiente»: se toca directamente.
    final button = tester.widget<ButtonStyleButton>(
        find.ancestor(of: find.text('Ver con el sonido'), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton)).first);
    button.onPressed!();
    var playing = false;
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 500));
      if (find.text('Detener').evaluate().isNotEmpty) {
        playing = true;
        break;
      }
      if (find.textContaining('No se pudo leer el sonido').evaluate().isNotEmpty) break;
    }
    expect(find.textContaining('No se pudo leer el sonido'), findsNothing);
    expect(playing, isTrue, reason: 'no empezó a sonar');
  });
}
