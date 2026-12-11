import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

/// Límites oficiales de WhatsApp para stickers animados.
class WaLimits {
  static const int size = 512;
  static const int maxAnimatedBytes = 500 * 1024;
  static const int safeAnimatedBytes = 490 * 1024; // margen de seguridad
  static const double maxAnimationSeconds = 10;
  static const double maxSoundSeconds = 5;
  static const int trayIcon = 96;
  static const int minStickersPerPack = 3;
  static const int maxStickersPerPack = 30;
  static const int maxPacks = 10;
}

class MediaException implements Exception {
  MediaException(this.message);
  final String message;
  @override
  String toString() => message;
}

String randomId([int bytes = 6]) {
  final r = Random.secure();
  return List.generate(bytes, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}

String _n(double v) => v.toStringAsFixed(3);

/// Lo que el usuario decidió en el editor y en la pantalla de sonido.
enum AudioMode { none, video, file, record }

/// Forma del recorte: sin recorte (se ajusta con fondo transparente), cuadrado,
/// rectángulo libre o círculo (cuadrado con lo de afuera transparente).
enum CropShape { none, square, rect, circle }

class EditSpec {
  EditSpec({
    required this.source,
    required this.isImage,
    required this.duration,
    required this.hasAudio,
    this.width = 0,
    this.height = 0,
  });

  /// Copia de trabajo ya normalizada (MP4 para videos/GIF, original para imágenes).
  final String source;
  final bool isImage;
  final double duration;
  final bool hasAudio;
  final int width; // tamaño en píxeles de la copia de trabajo (0 = desconocido)
  final int height;

  double start = 0;
  double end = 3;
  double speed = 1;
  CropShape cropShape = CropShape.none;
  /// Recorte en coordenadas relativas (0 a 1) de la imagen o video.
  double cropX = 0, cropY = 0, cropW = 1, cropH = 1;
  String text = '';
  Color textColor = Colors.white;

  AudioMode audioMode = AudioMode.none;
  String? audioSource; // m4a normalizado (archivo importado o grabación)
  double audioStart = 0;
  double audioDuration = 0;
  double volume = 1;
  bool loopAudio = true;

  double get clipSeconds => isImage ? 1 : (end - start) / speed;
}

class RenderResult {
  RenderResult({required this.webp, required this.thumb, required this.audio, required this.bytes, required this.seconds, required this.audioSeconds});
  final String webp;
  final String thumb;
  final String? audio;
  final int bytes;
  final double seconds;
  final double audioSeconds;
}

class Media {
  static Future<Directory> workDir() async {
    final t = await getTemporaryDirectory();
    final d = Directory('${t.path}/stickerlab_work');
    await d.create(recursive: true);
    return d;
  }

  static Future<bool> _run(List<String> args) async {
    final session = await FFmpegKit.executeWithArguments(args);
    final code = await session.getReturnCode();
    if (ReturnCode.isSuccess(code)) return true;
    final out = await session.getOutput();
    debugPrint('FFmpeg falló: ${args.join(' ')}\n$out');
    return false;
  }

  static Future<double> probeDuration(String path) async {
    final s = await FFprobeKit.getMediaInformation(path);
    final d = s.getMediaInformation()?.getDuration();
    return double.tryParse(d ?? '') ?? 0;
  }

  static Future<(int, int)> probeSize(String path) async {
    final s = await FFprobeKit.getMediaInformation(path);
    final streams = s.getMediaInformation()?.getStreams() ?? [];
    for (final st in streams) {
      if (st.getType() == 'video') return (st.getWidth() ?? 0, st.getHeight() ?? 0);
    }
    return (0, 0);
  }

  static Future<bool> probeHasAudio(String path) async {
    final s = await FFprobeKit.getMediaInformation(path);
    final streams = s.getMediaInformation()?.getStreams() ?? [];
    return streams.any((st) => st.getType() == 'audio');
  }

  static const imageExtensions = ['png', 'jpg', 'jpeg', 'jfif', 'webp', 'heic', 'heif', 'avif', 'bmp', 'tif', 'tiff'];
  static const videoExtensions = ['mp4', 'mov', 'm4v', 'avi', 'mkv', 'webm', '3gp', 'flv', 'wmv', 'mpeg', 'mpg', 'ts', 'mts', 'gif'];
  static const audioExtensions = ['mp3', 'wav', 'm4a', 'aac', 'ogg', 'opus', 'flac', 'amr', 'wma', 'aiff', 'aif', 'caf', '3gp', 'mka'];

  static String _ext(String p) => p.contains('.') ? p.split('.').last.toLowerCase() : '';
  static bool isImagePath(String p) => imageExtensions.contains(_ext(p));

  /// Prepara cualquier archivo para el editor:
  /// - Fotos (PNG, JPG, HEIC, WEBP…): se pasan a PNG, conservando la transparencia.
  /// - Videos y GIF: se pasan a un MP4 liviano que se puede previsualizar en Android e iOS.
  /// Si la extensión no dice qué es, se prueba como video y después como imagen.
  static Future<EditSpec> prepareSource(String original) async {
    if (isImagePath(original)) {
      final spec = await _prepareImage(original);
      if (spec != null) return spec;
      throw MediaException('No se pudo leer esa imagen. Probá con otra.');
    }
    final video = await _prepareVideo(original);
    if (video != null) return video;
    final image = await _prepareImage(original);
    if (image != null) return image;
    throw MediaException('No se pudo leer ese archivo. Probá con otro video, GIF o foto.');
  }

  static Future<EditSpec?> _prepareImage(String original) async {
    final dir = await workDir();
    final out = '${dir.path}/img_${randomId()}.png';
    final ok = await _run([
      '-y', '-i', original,
      '-frames:v', '1',
      '-vf', "scale='min(1024,iw)':-1,format=rgba",
      out,
    ]);
    if (!ok || !await File(out).exists()) return null;
    final (w, h) = await probeSize(out);
    return EditSpec(source: out, isImage: true, duration: 1, hasAudio: false, width: w, height: h)
      ..start = 0
      ..end = 1;
  }

  static Future<EditSpec?> _prepareVideo(String original) async {
    final dir = await workDir();
    final out = '${dir.path}/src_${randomId()}.mp4';
    final ok = await _run([
      '-y', '-i', original,
      '-t', '180', // hasta 3 minutos del original
      '-vf', "scale='trunc(min(720,iw)/2)*2':'trunc(ow/a/2)*2'",
      '-c:v', 'libx264', '-preset', 'ultrafast', '-crf', '23', '-pix_fmt', 'yuv420p',
      '-c:a', 'aac', '-b:a', '128k', '-ac', '2',
      out,
    ]);
    if (!ok) return null;
    final duration = await probeDuration(out);
    // Un solo cuadro (por ejemplo una foto con extensión rara): mejor tratarlo como imagen.
    if (duration < 0.2) return null;
    final hasAudio = await probeHasAudio(out);
    final (w, h) = await probeSize(out);
    final spec = EditSpec(source: out, isImage: false, duration: duration, hasAudio: hasAudio, width: w, height: h);
    spec.start = 0;
    spec.end = min(duration, 3);
    return spec;
  }

  /// Convierte un audio en cualquier formato a M4A (AAC), que suena en Android e iOS.
  static Future<String> prepareAudio(String original) async {
    final dir = await workDir();
    final out = '${dir.path}/aud_${randomId()}.m4a';
    final ok = await _run(['-y', '-i', original, '-vn', '-t', '600', '-c:a', 'aac', '-b:a', '128k', '-ac', '2', out]);
    if (!ok) throw MediaException('No se pudo leer ese audio. Probá con otro archivo.');
    return out;
  }

  /// Dibuja el texto del sticker en un PNG transparente de 512×512 (sin depender de fuentes de FFmpeg).
  static Future<String?> renderTextOverlay(String text, Color color) async {
    if (text.trim().isEmpty) return null;
    const size = 512.0;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, size, size));
    final style = TextStyle(fontSize: 64, fontWeight: FontWeight.w900, height: 1.05);
    final outline = TextPainter(
      text: TextSpan(
        text: text,
        style: style.copyWith(
          foreground: Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 12
            ..strokeJoin = StrokeJoin.round
            ..color = color.computeLuminance() > 0.5 ? Colors.black : Colors.white,
        ),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
      maxLines: 3,
    )..layout(maxWidth: size - 40);
    final fill = TextPainter(
      text: TextSpan(text: text, style: style.copyWith(color: color)),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
      maxLines: 3,
    )..layout(maxWidth: size - 40);
    final offset = Offset((size - fill.width) / 2, size - fill.height - 28);
    outline.paint(canvas, offset);
    fill.paint(canvas, offset);
    final image = await recorder.endRecording().toImage(size.toInt(), size.toInt());
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    if (bytes == null) return null;
    final dir = await workDir();
    final path = '${dir.path}/txt_${randomId()}.png';
    await File(path).writeAsBytes(Uint8List.view(bytes.buffer));
    return path;
  }

  static List<String> _inputs(EditSpec s, {bool forThumb = false}) {
    if (s.isImage) {
      return forThumb ? ['-i', s.source] : ['-loop', '1', '-t', '1', '-i', s.source];
    }
    return ['-ss', _n(s.start), '-t', _n(s.end - s.start), '-i', s.source];
  }

  static String _cropFilter(EditSpec s) {
    if (s.cropShape == CropShape.none) return '';
    final w = s.cropW.clamp(0.01, 1.0), h = s.cropH.clamp(0.01, 1.0);
    final x = s.cropX.clamp(0.0, 1.0 - w), y = s.cropY.clamp(0.0, 1.0 - h);
    return 'crop=trunc(iw*${_n(w)}/2)*2:trunc(ih*${_n(h)}/2)*2:trunc(iw*${_n(x)}):trunc(ih*${_n(y)})';
  }

  static String _frameFilter(EditSpec s) => (s.cropShape == CropShape.square || s.cropShape == CropShape.circle)
      ? 'scale=512:512'
      : 'scale=512:512:force_original_aspect_ratio=decrease,pad=512:512:(ow-iw)/2:(oh-ih)/2:color=black@0';

  /// Arma el filtro: recorte → 512×512 → máscara de círculo → texto.
  /// [maskIndex] y [textIndex] son las posiciones de esas entradas (-1 si no hay).
  static (String, String) _graph(EditSpec s, {required int fps, required int maskIndex, required int textIndex, bool forThumb = false}) {
    final parts = <String>[];
    if (!s.isImage && !forThumb && s.speed != 1) parts.add('setpts=PTS/${_n(s.speed)}');
    if (!forThumb) parts.add('fps=$fps');
    final crop = _cropFilter(s);
    if (crop.isNotEmpty) parts.add(crop);
    parts.add('format=rgba');
    parts.add(_frameFilter(s));
    final graph = StringBuffer('[0:v]${parts.join(',')}[b]');
    var last = '[b]';
    if (maskIndex >= 0) {
      graph.write(';[$maskIndex:v]scale=512:512,format=gray[m];$last[m]alphamerge[c]');
      last = '[c]';
    }
    if (textIndex >= 0) {
      graph.write(';$last[$textIndex:v]overlay=0:0:format=auto[o]');
      last = '[o]';
    }
    return (graph.toString(), last);
  }

  /// Máscara para el recorte en círculo: blanco = se ve, negro = transparente.
  static Future<String> _circleMask() async {
    const size = 512.0;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, size, size));
    canvas.drawRect(const Rect.fromLTWH(0, 0, size, size), Paint()..color = Colors.black);
    canvas.drawCircle(const Offset(size / 2, size / 2), size / 2 - 1, Paint()
      ..color = Colors.white
      ..isAntiAlias = true);
    final image = await recorder.endRecording().toImage(size.toInt(), size.toInt());
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final dir = await workDir();
    final path = '${dir.path}/mask_${randomId()}.png';
    await File(path).writeAsBytes(Uint8List.view(bytes!.buffer));
    return path;
  }

  /// Crea el WebP animado de 512×512 y lo comprime hasta que quede bajo 500 KB.
  static Future<RenderResult> renderSticker(EditSpec s, {void Function(String)? onStep}) async {
    final dir = await workDir();
    final id = randomId();
    final textPng = await renderTextOverlay(s.text, s.textColor);
    final maskPng = s.cropShape == CropShape.circle ? await _circleMask() : null;
    final extraInputs = <String>[
      if (maskPng != null) ...['-i', maskPng],
      if (textPng != null) ...['-i', textPng],
    ];
    final maskIndex = maskPng == null ? -1 : 1;
    final textIndex = textPng == null ? -1 : (maskPng == null ? 1 : 2);

    // Intentos de calidad: de mejor a más liviano.
    final attempts = s.isImage
        ? const [(2, 85), (2, 70), (2, 50), (2, 30)]
        : const [(15, 80), (15, 65), (12, 55), (12, 40), (10, 35), (10, 25), (8, 20)];

    final webp = '${dir.path}/st_$id.webp';
    var bytes = 0;
    var done = false;
    for (final (fps, quality) in attempts) {
      onStep?.call('Creando sticker (calidad $quality)…');
      final old = File(webp);
      if (await old.exists()) await old.delete();
      final (graph, label) = _graph(s, fps: fps, maskIndex: maskIndex, textIndex: textIndex);
      // libwebp_anim junta cuadros iguales: con una foto deja UN solo cuadro y el
      // archivo sale como WebP fijo, que WhatsApp rechaza en un paquete animado.
      // Por eso las fotos usan libwebp, y siempre se comprueba que salga animado.
      final codecs = s.isImage ? ['libwebp'] : ['libwebp_anim', 'libwebp'];
      for (final codec in codecs) {
        final ok = await _run([
          '-y', ..._inputs(s), ...extraInputs,
          '-filter_complex', graph,
          '-map', label, '-an',
          '-c:v', codec, '-lossless', '0', '-quality', '$quality', '-compression_level', '4',
          '-loop', '0',
          webp,
        ]);
        if (ok && await isAnimatedWebp(webp)) break;
        final bad = File(webp);
        if (await bad.exists()) await bad.delete();
      }
      final f = File(webp);
      if (!await f.exists()) continue;
      bytes = await f.length();
      if (bytes > 0 && bytes <= WaLimits.safeAnimatedBytes) {
        done = true;
        break;
      }
    }
    if (!done) {
      throw MediaException('El sticker pesa demasiado para WhatsApp. Recortá un tramo más corto e intentá de nuevo.');
    }

    onStep?.call('Creando miniatura…');
    final thumb = '${dir.path}/th_$id.png';
    final (thumbGraph, thumbLabel) = _graph(s, fps: 1, maskIndex: maskIndex, textIndex: textIndex, forThumb: true);
    final okThumb = await _run([
      '-y', ..._inputs(s, forThumb: true), ...extraInputs,
      '-filter_complex', thumbGraph,
      '-map', thumbLabel, '-frames:v', '1',
      thumb,
    ]);
    if (!okThumb) throw MediaException('No se pudo crear la miniatura del sticker.');

    String? audio;
    var audioSeconds = 0.0;
    if (s.audioMode != AudioMode.none) {
      onStep?.call('Preparando sonido…');
      audio = '${dir.path}/au_$id.m4a';
      final List<String> args;
      if (s.audioMode == AudioMode.video) {
        args = [
          '-y', '-ss', _n(s.start), '-t', _n(s.end - s.start), '-i', s.source, '-vn',
          '-af', 'atempo=${_n(s.speed.clamp(0.5, 2.0))},volume=${_n(s.volume)}',
          '-t', _n(WaLimits.maxSoundSeconds), '-c:a', 'aac', '-b:a', '96k', audio,
        ];
      } else {
        final src = s.audioSource;
        if (src == null) throw MediaException('Falta elegir o grabar el sonido.');
        args = [
          '-y', '-ss', _n(s.audioStart), '-i', src, '-vn',
          '-af', 'volume=${_n(s.volume)}',
          '-t', _n(WaLimits.maxSoundSeconds), '-c:a', 'aac', '-b:a', '96k', audio,
        ];
      }
      if (!await _run(args)) throw MediaException('No se pudo preparar el sonido.');
      audioSeconds = await probeDuration(audio);
    }

    return RenderResult(webp: webp, thumb: thumb, audio: audio, bytes: bytes, seconds: s.clipSeconds, audioSeconds: audioSeconds);
  }

  /// true si el archivo es un WebP animado (tiene el bloque ANIM al principio).
  static Future<bool> isAnimatedWebp(String path) async {
    final f = File(path);
    if (!await f.exists()) return false;
    final raf = await f.open();
    try {
      final head = await raf.read(64);
      final text = String.fromCharCodes(head);
      return text.startsWith('RIFF') && text.contains('WEBPVP8X') && text.contains('ANIM');
    } finally {
      await raf.close();
    }
  }

  /// Convierte un sticker que quedó como WebP fijo en uno animado (2 cuadros iguales).
  /// Sirve para arreglar stickers hechos con versiones anteriores de la app.
  static Future<bool> ensureAnimated(String path) async {
    if (await isAnimatedWebp(path)) return true;
    final dir = await workDir();
    for (final quality in [80, 60, 40]) {
      final tmp = '${dir.path}/fix_${randomId()}.webp';
      final ok = await _run([
        '-y', '-loop', '1', '-t', '1', '-i', path,
        '-vf', 'fps=2,format=rgba',
        '-c:v', 'libwebp', '-lossless', '0', '-quality', '$quality', '-loop', '0',
        tmp,
      ]);
      final f = File(tmp);
      if (ok && await isAnimatedWebp(tmp) && await f.length() <= WaLimits.safeAnimatedBytes) {
        await f.copy(path);
        await f.delete();
        return true;
      }
      if (await f.exists()) await f.delete();
    }
    return false;
  }

  /// Ícono del paquete: PNG de 96×96.
  static Future<bool> makeTray(String thumbPng, String outPng) =>
      _run(['-y', '-i', thumbPng, '-vf', 'scale=96:96', '-compression_level', '9', outPng]);
}
