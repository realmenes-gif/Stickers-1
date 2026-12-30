// Prueba en un teléfono Android de verdad (emulador sin servicios de Google,
// como un Huawei): un video con sonido tiene que mostrar la onda y poder
// escucharse en la pantalla de sonido.
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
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

    await tester.scrollUntilVisible(find.text('Ver con el sonido'), 300, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Ver con el sonido'));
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
