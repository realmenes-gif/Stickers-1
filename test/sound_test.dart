// Comprueba con el FFmpeg del sistema que el sonido para WhatsApp sale con el
// formato que pide la documentación oficial: Opus en Ogg (o AAC en .m4a), mono,
// 10 s o menos y 1 MB o menos.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stickerlab/media.dart';

void main() {
  final hasFfmpeg = Process.runSync('which', ['ffmpeg']).exitCode == 0;
  final dir = Directory.systemTemp.createTempSync('sound');

  Map<String, dynamic> probe(String path) {
    final r = Process.runSync('ffprobe', [
      '-v', 'error', '-print_format', 'json', '-show_format', '-show_streams', path,
    ]);
    return jsonDecode(r.stdout as String) as Map<String, dynamic>;
  }

  for (final seconds in [1, 4, 14]) {
    final input = '${dir.path}/in_$seconds.m4a';
    setUpAll(() {
      if (!hasFfmpeg) return;
      Process.runSync('ffmpeg', [
        '-v', 'error', '-y', '-f', 'lavfi', '-i', 'sine=frequency=440:duration=$seconds',
        '-ac', '2', '-c:a', 'aac', '-b:a', '96k', input,
      ]);
    });

    for (final opus in [true, false]) {
      test('sonido de $seconds s en ${opus ? 'opus' : 'm4a'}', () {
        final out = '${dir.path}/out_$seconds.${opus ? 'opus' : 'm4a'}';
        final args = Media.waSoundArgs(input, out, opus: opus);
        final r = Process.runSync('ffmpeg', ['-v', 'error', ...args]);
        expect(r.exitCode, 0, reason: r.stderr.toString());

        final info = probe(out);
        final stream = (info['streams'] as List).first as Map<String, dynamic>;
        expect(stream['codec_name'], opus ? 'opus' : 'aac');
        expect(stream['channels'], 1);
        final format = info['format'] as Map<String, dynamic>;
        expect(format['format_name'], opus ? 'ogg' : contains('mp4'));
        final duration = double.parse(format['duration'] as String);
        expect(duration, lessThanOrEqualTo(WaLimits.waSoundMaxSeconds));
        expect(duration, greaterThan(0.5));
        expect(File(out).lengthSync(), lessThanOrEqualTo(WaLimits.waSoundMaxBytes));
        expect(File(out).lengthSync(), lessThan(100 * 1024)); // lo recomendado
      }, skip: hasFfmpeg ? false : 'sin ffmpeg');
    }
  }

  test('el .m4a no lleva lista de edición (elst)', () {
    final out = '${dir.path}/out_4.m4a';
    if (!File(out).existsSync()) {
      final r = Process.runSync('ffmpeg', ['-v', 'error', ...Media.waSoundArgs('${dir.path}/in_4.m4a', out, opus: false)]);
      expect(r.exitCode, 0);
    }
    final bytes = File(out).readAsBytesSync();
    expect(String.fromCharCodes(bytes).contains('elst'), isFalse);
  }, skip: hasFfmpeg ? false : 'sin ffmpeg');
}
