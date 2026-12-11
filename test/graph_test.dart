// Comprueba con el FFmpeg del sistema (viene en las máquinas de GitHub) que los
// filtros que arma la app para cada recorte y cada borde son válidos.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stickerlab/media.dart';

void main() {
  final hasFfmpeg = Process.runSync('which', ['ffmpeg']).exitCode == 0;
  final dir = Directory.systemTemp.createTempSync('graph');
  final video = '${dir.path}/v.mp4';
  final mask = '${dir.path}/m.png';
  final text = '${dir.path}/t.png';

  setUpAll(() {
    if (!hasFfmpeg) return;
    Process.runSync('ffmpeg', ['-v', 'error', '-y', '-f', 'lavfi', '-i', 'testsrc=size=640x360:rate=30:duration=3', '-pix_fmt', 'yuv420p', video]);
    Process.runSync('ffmpeg', ['-v', 'error', '-y', '-f', 'lavfi', '-i', 'color=white:s=640x360', '-frames:v', '1', mask]);
    Process.runSync('ffmpeg', ['-v', 'error', '-y', '-f', 'lavfi', '-i', 'color=black@0.0:s=512x512,format=rgba', '-frames:v', '1', text]);
  });

  for (final shape in CropShape.values) {
    for (final style in OutlineStyle.values) {
      for (final (withText, inside) in [(false, false), (true, false), (false, true)]) {
        test('recorte $shape, borde $style, texto $withText, por dentro $inside', () {
          final s = EditSpec(source: video, isImage: false, duration: 3, hasAudio: false, width: 640, height: 360)
            ..start = 0.5
            ..end = 2
            ..speed = 1.5
            ..cropShape = shape
            ..borderStyle = style
            ..borderColor = Colors.red
            ..borderWidth = 14
            ..borderInside = inside;
          if (shape == CropShape.square || shape == CropShape.circle) {
            s
              ..cropX = 0.2
              ..cropY = 0.1
              ..cropW = 0.5
              ..cropH = 0.5 * 640 / 360;
          } else if (shape == CropShape.rect) {
            s
              ..cropX = 0.1
              ..cropY = 0.1
              ..cropW = 0.6
              ..cropH = 0.5;
          } else if (shape == CropShape.free) {
            s.maskStrokes.add(MaskStroke(add: true, lasso: false, points: [const Offset(0.5, 0.5)]));
            s.maskBounds = const Rect.fromLTWH(0.2, 0.1, 0.5, 0.8);
          }
          final masked = shape == CropShape.circle || shape == CropShape.free;
          final textIndex = withText ? (masked ? 2 : 1) : -1;
          final (graph, label) = Media.graphForTest(s, maskIndex: masked ? 1 : -1, textIndex: textIndex);
          final out = '${dir.path}/o_${shape.name}_${style.name}_${withText}_$inside.png';
          final r = Process.runSync('ffmpeg', [
            '-v', 'error', '-y', '-ss', '0.5', '-t', '1', '-i', video,
            if (masked) ...['-i', mask],
            if (withText) ...['-i', text],
            '-filter_complex', graph, '-map', label, '-frames:v', '1', out,
          ]);
          expect(r.exitCode, 0, reason: '${r.stderr}\n$graph');
          expect(File(out).existsSync(), isTrue);
        }, skip: hasFfmpeg ? false : 'FFmpeg no está instalado');
      }
    }
  }
}
