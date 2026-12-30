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
  /// Límites de WhatsApp para el sonido de un sticker (desde dic. 2026).
  static const double waSoundMaxSeconds = 10;
  static const int waSoundMaxBytes = 1024 * 1024;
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
/// rectángulo libre, círculo (cuadrado con lo de afuera transparente) o
/// contorno: se detecta solo y se ajusta con pincel o lazo (lo de afuera queda transparente).
enum CropShape { none, square, rect, circle, free }

/// Borde alrededor de la silueta (o de la forma del recorte).
enum OutlineStyle { none, solid, double, glow, shadow }

/// Un ajuste manual del contorno: pincel o lazo, para agregar o quitar.
/// Los puntos van en coordenadas relativas (0 a 1) de la imagen; [radius] es
/// relativo al ancho de la imagen.
class MaskStroke {
  MaskStroke({required this.add, required this.lasso, required this.points, this.radius = 0.04});
  final bool add;
  final bool lasso;
  final List<Offset> points;
  final double radius;

  /// Dibuja el trazo dentro de [area] (la imagen en pantalla o en la máscara).
  void paintInto(Canvas canvas, Rect area, Paint paint) {
    if (points.isEmpty) return;
    final pts = [for (final p in points) Offset(area.left + p.dx * area.width, area.top + p.dy * area.height)];
    if (lasso) {
      if (pts.length < 3) return;
      canvas.drawPath(Path()..addPolygon(pts, true), paint..style = PaintingStyle.fill);
      return;
    }
    final r = radius * area.width;
    if (pts.length == 1) {
      canvas.drawCircle(pts.first, r, paint..style = PaintingStyle.fill);
      return;
    }
    canvas.drawPath(
      Path()..addPolygon(pts, false),
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }
}

Future<ui.Image> loadUiImage(String path) async {
  final codec = await ui.instantiateImageCodec(await File(path).readAsBytes());
  return (await codec.getNextFrame()).image;
}

class EditSpec {
  EditSpec({
    required this.source,
    required this.isImage,
    required this.duration,
    required this.hasAudio,
    this.width = 0,
    this.height = 0,
  });

  /// Copia de trabajo ya normalizada (MP4 para videos/GIF, PNG para imágenes).
  /// Cambia si se quita el fondo de una foto; [originalSource] guarda la de antes.
  String source;
  String? originalSource;
  /// Copia con transparencia para crear el sticker (stickers WebP animados).
  /// Si es null se usa [source].
  String? renderSource;

  /// Si se está editando un sticker guardado: dónde está, para reemplazarlo.
  String? replacePackId;
  String? replaceStickerId;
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
  /// Contorno: recorte automático (PNG con fondo transparente, del mismo tamaño
  /// que [source]) más los ajustes manuales encima.
  String? maskBase;
  List<MaskStroke> maskStrokes = [];
  Rect? maskBounds; // se calcula al crear el sticker

  bool get hasMask => cropShape == CropShape.free && (maskBase != null || maskStrokes.isNotEmpty);

  String text = '';
  Color textColor = Colors.white;

  OutlineStyle borderStyle = OutlineStyle.none;
  Color borderColor = Colors.white;
  double borderWidth = 12; // píxeles sobre 512
  /// true = el borde va por dentro de la silueta (la imagen mantiene su tamaño
  /// y el borde tapa la orilla); false = por fuera (la imagen se achica un poco).
  bool borderInside = false;

  bool get borderCanBeInside => borderStyle == OutlineStyle.solid || borderStyle == OutlineStyle.double;

  AudioMode audioMode = AudioMode.none;
  String? audioSource; // m4a normalizado (archivo importado o grabación)
  double audioStart = 0;
  double audioDuration = 0;
  /// Velocidad del sonido elegido o grabado (con el audio del video se usa [speed]).
  double audioSpeed = 1;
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

  static Future<bool> runFfmpeg(List<String> args) => _run(args);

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
    return ['-ss', _n(s.start), '-t', _n(s.end - s.start), '-i', s.renderSource ?? s.source];
  }

  static String _cropFilter(EditSpec s) {
    if (s.cropShape == CropShape.none) return '';
    if (s.cropShape == CropShape.free && (!s.hasMask || s.maskBounds == null)) return '';
    final box = s.cropShape == CropShape.free ? s.maskBounds! : Rect.fromLTWH(s.cropX, s.cropY, s.cropW, s.cropH);
    if (s.width > 0 && s.height > 0) {
      // En píxeles exactos, redondeando hacia afuera, y con un margen en el
      // contorno para que la silueta no quede cortada recta en una orilla.
      final pad = s.cropShape == CropShape.free ? (max(s.width, s.height) * 0.01).ceil() + 1 : 0;
      var x0 = (box.left * s.width).floor() - pad;
      var y0 = (box.top * s.height).floor() - pad;
      var x1 = (box.right * s.width).ceil() + pad;
      var y1 = (box.bottom * s.height).ceil() + pad;
      x0 = x0.clamp(0, s.width - 2);
      y0 = y0.clamp(0, s.height - 2);
      x1 = x1.clamp(x0 + 2, s.width);
      y1 = y1.clamp(y0 + 2, s.height);
      // Ancho y alto pares (lo pide el códec); si no cabe hacia afuera, se corre el inicio.
      if ((x1 - x0).isOdd) {
        if (x1 < s.width) {
          x1++;
        } else if (x0 > 0) {
          x0--;
        } else {
          x1--;
        }
      }
      if ((y1 - y0).isOdd) {
        if (y1 < s.height) {
          y1++;
        } else if (y0 > 0) {
          y0--;
        } else {
          y1--;
        }
      }
      return 'crop=${x1 - x0}:${y1 - y0}:$x0:$y0';
    }
    final w = box.width.clamp(0.01, 1.0), h = box.height.clamp(0.01, 1.0);
    final x = box.left.clamp(0.0, 1.0 - w), y = box.top.clamp(0.0, 1.0 - h);
    return 'crop=trunc(iw*${_n(w)}/2)*2:trunc(ih*${_n(h)}/2)*2:trunc(iw*${_n(x)}):trunc(ih*${_n(y)})';
  }

  static String _frameFilter(EditSpec s) => (s.cropShape == CropShape.square || s.cropShape == CropShape.circle)
      ? 'scale=512:512'
      : 'scale=512:512:force_original_aspect_ratio=decrease,pad=512:512:(ow-iw)/2:(oh-ih)/2:color=black@0';

  /// Arma el filtro: recorte → 512×512 → máscara de círculo → texto.
  /// [maskIndex] y [textIndex] son las posiciones de esas entradas (-1 si no hay).
  static String _hex(Color c) => '0x${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

  /// Lugar que se deja alrededor para que el borde no quede cortado.
  static int _borderMargin(EditSpec s) {
    final r = s.borderWidth;
    if (s.borderInside && s.borderCanBeInside) return 3;
    switch (s.borderStyle) {
      case OutlineStyle.none:
        return 0;
      case OutlineStyle.solid:
        return (r * 1.15 + 3).round();
      case OutlineStyle.double:
        return (r * 1.6 + 3).round();
      case OutlineStyle.glow:
        return (r * 1.9 + 3).round();
      case OutlineStyle.shadow:
        return (r * 1.4 + 4).round();
    }
  }

  /// Capa de color con la forma de [alphaFrom] agrandada: el borde.
  /// gblur + lut agranda la silueta de forma redondeada (como dilatar).
  static String _layer(String src, String id, double sigma, String lut, Color color, {int shift = 0}) {
    final move = shift > 0 ? 'pad=${512 + shift}:${512 + shift}:$shift:$shift:color=black@0,crop=512:512:0:0,' : '';
    return '[${src}a]${move}format=rgba,alphaextract,gblur=sigma=${sigma.toStringAsFixed(2)},lut=c0=\'$lut\'[${id}m];'
        '[${src}c]drawbox=x=0:y=0:w=iw:h=ih:color=${_hex(color)}:t=fill,format=rgb24[${id}k];'
        '[${id}k][${id}m]alphamerge[$id]';
  }

  /// Silueta achicada [sigma] (gblur + umbral alto = erosión redondeada).
  static String _eroded(String src, String id, double sigma) =>
      '[$src]format=rgba,alphaextract,gblur=sigma=${sigma.toStringAsFixed(2)},lut=c0=\'clip((val-238)*16,0,255)\'[$id]';

  static String _colored(String src, String id, Color color, String alpha) =>
      '[$src]drawbox=x=0:y=0:w=iw:h=ih:color=${_hex(color)}:t=fill,format=rgb24[${id}k];[${id}k][$alpha]alphamerge[$id]';

  /// Borde por dentro: franja entre la silueta y la silueta achicada, encima de la imagen.
  static String _insideBorder(EditSpec s, String input, String output) {
    final r = s.borderWidth;
    if (s.borderStyle == OutlineStyle.solid) {
      return '${input}split=4[bo][ia][ib][ic];[ia]format=rgba,alphaextract[iao];${_eroded('ib', 'ie1', r / 1.5)};'
          '[iao][ie1]blend=all_mode=subtract[im1];${_colored('ic', 'il1', s.borderColor, 'im1')};'
          '[bo][il1]overlay=format=auto$output';
    }
    final inner = s.borderColor.computeLuminance() > 0.8 ? Colors.black : Colors.white;
    return '${input}split=5[bo][ia][ib][ic][id];[ia]format=rgba,alphaextract[iao];'
        '${_eroded('ib', 'ie1x', r / 1.5)};[ie1x]split[ie1][ie1b];${_eroded('ic', 'ie2', r * 1.45 / 1.5)};'
        '[iao][ie1]blend=all_mode=subtract[im1];[ie1b][ie2]blend=all_mode=subtract[im2];[id]split[ix1][ix2];'
        '${_colored('ix1', 'il1', s.borderColor, 'im1')};${_colored('ix2', 'il2', inner, 'im2')};'
        '[bo][il1]overlay=format=auto[it1];[it1][il2]overlay=format=auto$output';
  }

  static String _border(EditSpec s, String input, String output) {
    final r = s.borderWidth;
    const hard = 'clip((val-4)*48,0,255)';
    if (s.borderInside && s.borderCanBeInside) return _insideBorder(s, input, output);
    switch (s.borderStyle) {
      case OutlineStyle.none:
        return '';
      case OutlineStyle.solid:
        return '${input}split=3[bo][b1a][b1c];${_layer('b1', 'l1', r / 2, hard, s.borderColor)};[l1][bo]overlay=format=auto$output';
      case OutlineStyle.double:
        final inner = s.borderColor.computeLuminance() > 0.8 ? Colors.black : Colors.white;
        return '${input}split=5[bo][b1a][b1c][b2a][b2c];'
            '${_layer('b1', 'l1', r * 0.75, hard, s.borderColor)};'
            '${_layer('b2', 'l2', r * 0.3, hard, inner)};'
            '[l1][l2]overlay=format=auto[l12];[l12][bo]overlay=format=auto$output';
      case OutlineStyle.glow:
        return '${input}split=3[bo][b1a][b1c];${_layer('b1', 'l1', r * 0.8, 'clip(val*4,0,255)', s.borderColor)};[l1][bo]overlay=format=auto$output';
      case OutlineStyle.shadow:
        return '${input}split=3[bo][b1a][b1c];${_layer('b1', 'l1', r / 2.5, 'val*0.6', s.borderColor, shift: (r * 0.6).round() + 2)};[l1][bo]overlay=format=auto$output';
    }
  }

  /// Arma el filtro: recorte → tamaño → máscara (círculo o contorno) → 512×512 → borde → texto.
  /// [maskIndex] y [textIndex] son las posiciones de esas entradas (-1 si no hay).
  static (String, String) _graph(EditSpec s, {required int fps, required int maskIndex, required int textIndex, bool forThumb = false}) {
    final parts = <String>[];
    if (!s.isImage && !forThumb && s.speed != 1) parts.add('setpts=PTS/${_n(s.speed)}');
    if (!forThumb) parts.add('fps=$fps');
    final crop = _cropFilter(s);
    if (crop.isNotEmpty) parts.add(crop);
    parts.add('format=rgba');

    final inner = 512 - 2 * _borderMargin(s);
    final fit = 'scale=$inner:$inner:force_original_aspect_ratio=decrease';
    final square = 'scale=$inner:$inner';
    const pad = 'pad=512:512:(ow-iw)/2:(oh-ih)/2:color=black@0';
    final squareShape = s.cropShape == CropShape.square || s.cropShape == CropShape.circle;
    final masked = maskIndex >= 0;

    parts.add(squareShape ? square : fit);
    // Sin máscara se rellena a 512 de una vez; con máscara, después de aplicarla
    // para que el relleno quede transparente de verdad.
    if (!masked) parts.add(pad);
    final graph = StringBuffer('[0:v]${parts.join(',')}[b]');
    var last = '[b]';
    if (masked) {
      final maskChain = s.cropShape == CropShape.circle
          ? '$square,format=gray'
          : '${crop.isEmpty ? '' : '$crop,'}$fit,format=gray';
      graph.write(';[$maskIndex:v]$maskChain[m];$last[m]alphamerge,$pad[c]');
      last = '[c]';
    }
    if (s.borderStyle != OutlineStyle.none) {
      graph.write(';${_border(s, last, '[e]')}');
      last = '[e]';
    }
    if (textIndex >= 0) {
      graph.write(';$last[$textIndex:v]overlay=0:0:format=auto[o]');
      last = '[o]';
    }
    return (graph.toString(), last);
  }

  /// Solo para pruebas: el filtro de FFmpeg que se usaría.
  @visibleForTesting
  static (String, String) graphForTest(EditSpec s, {required int maskIndex, required int textIndex}) =>
      _graph(s, fps: 15, maskIndex: maskIndex, textIndex: textIndex);

  /// Arma la máscara del contorno al tamaño de [EditSpec.source]: blanco = se
  /// ve, negro = transparente. Devuelve también el rectángulo (relativo) que
  /// ocupa lo que se ve, para recortar ahí. null si el contorno quedó vacío.
  static Future<(String, Rect)?> buildMask(EditSpec s) async {
    final w = s.width, h = s.height;
    if (w <= 0 || h <= 0) return null;
    final full = Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, full);
    canvas.drawRect(full, Paint()..color = Colors.black);
    if (s.maskBase != null) {
      final base = await loadUiImage(s.maskBase!);
      canvas.drawImageRect(
        base,
        Rect.fromLTWH(0, 0, base.width.toDouble(), base.height.toDouble()),
        full,
        Paint()..colorFilter = const ColorFilter.mode(Colors.white, BlendMode.srcIn),
      );
    }
    for (final st in s.maskStrokes) {
      st.paintInto(canvas, full, Paint()
        ..color = st.add ? Colors.white : Colors.black
        ..isAntiAlias = true);
    }
    final image = await recorder.endRecording().toImage(w, h);
    final raw = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (raw == null) return null;
    var l = w, t = h, r = -1, b = -1;
    for (var y = 0; y < h; y++) {
      final row = y * w * 4;
      for (var x = 0; x < w; x++) {
        if (raw.getUint8(row + x * 4) > 127) {
          if (x < l) l = x;
          if (x > r) r = x;
          if (y < t) t = y;
          if (y > b) b = y;
        }
      }
    }
    if (r < 0) return null;
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    final dir = await workDir();
    final out = '${dir.path}/fmask_${randomId()}.png';
    await File(out).writeAsBytes(Uint8List.view(png!.buffer));
    final bounds = Rect.fromLTRB(l / w, t / h, (r + 1) / w, (b + 1) / h);
    return (out, bounds);
  }

  /// Saca un cuadro del video (o la foto) para detectar el contorno.
  static Future<String?> frameForDetection(EditSpec s) async {
    if (s.isImage) return s.source;
    final dir = await workDir();
    final out = '${dir.path}/frame_${randomId()}.png';
    final ok = await _run(['-y', '-ss', _n(s.start), '-i', s.source, '-frames:v', '1', out]);
    return ok ? out : null;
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
  /// Texto y máscara como entradas extra de FFmpeg.
  static Future<(List<String>, int, int)> _extras(EditSpec s) async {
    final textPng = await renderTextOverlay(s.text, s.textColor);
    String? maskPng;
    if (s.cropShape == CropShape.circle) {
      maskPng = await _circleMask();
    } else if (s.hasMask) {
      final built = await buildMask(s);
      if (built == null) throw MediaException('El contorno quedó vacío. Agregá con el pincel lo que querés dejar.');
      maskPng = built.$1;
      s.maskBounds = built.$2;
    }
    final extraInputs = <String>[
      if (maskPng != null) ...['-i', maskPng],
      if (textPng != null) ...['-i', textPng],
    ];
    final maskIndex = maskPng == null ? -1 : 1;
    final textIndex = textPng == null ? -1 : (maskPng == null ? 1 : 2);
    return (extraInputs, maskIndex, textIndex);
  }

  /// Un cuadro del sticker tal como va a quedar (para la vista previa del borde).
  static Future<String?> renderPreview(EditSpec s) async {
    final (extraInputs, maskIndex, textIndex) = await _extras(s);
    final dir = await workDir();
    final out = '${dir.path}/pv_${randomId()}.png';
    final (graph, label) = _graph(s, fps: 1, maskIndex: maskIndex, textIndex: textIndex, forThumb: true);
    final ok = await _run(['-y', ..._inputs(s, forThumb: true), ...extraInputs, '-filter_complex', graph, '-map', label, '-frames:v', '1', out]);
    return ok ? out : null;
  }

  /// Vista previa animada del sticker tal como va a quedar (recorte, contorno,
  /// texto, borde y velocidad), más chica y liviana que el sticker de verdad.
  /// Devuelve un WebP animado o null si no se pudo.
  static Future<String?> renderMotionPreview(EditSpec s) async {
    if (s.isImage) return renderPreview(s);
    final (extraInputs, maskIndex, textIndex) = await _extras(s);
    final dir = await workDir();
    final out = '${dir.path}/mv_${randomId()}.webp';
    final (graph, label) = _graph(s, fps: 12, maskIndex: maskIndex, textIndex: textIndex);
    for (final codec in ['libwebp_anim', 'libwebp']) {
      final ok = await _run([
        '-y', ..._inputs(s), ...extraInputs,
        '-filter_complex', '$graph;${label}scale=320:320[pv]',
        '-map', '[pv]', '-an',
        '-c:v', codec, '-lossless', '0', '-quality', '45', '-compression_level', '1',
        '-loop', '0', out,
      ]);
      if (ok && await File(out).exists()) return out;
    }
    return null;
  }

  /// Recorta [region] (relativo) de un cuadro, busca el contorno ahí adentro y
  /// devuelve un PNG del tamaño completo con el resultado en su lugar. Sirve
  /// para «Mejorar con lo marcado»: así el detector se concentra en lo que la
  /// persona señaló (por ejemplo un escudo sobre una camiseta).
  static Future<(String, Rect)?> regionForRefine(EditSpec s, Rect region) async {
    final frame = await frameForDetection(s);
    if (frame == null || s.width <= 0 || s.height <= 0) return null;
    final x = (region.left * s.width).floor().clamp(0, s.width - 2);
    final y = (region.top * s.height).floor().clamp(0, s.height - 2);
    final w = (region.width * s.width).ceil().clamp(2, s.width - x);
    final h = (region.height * s.height).ceil().clamp(2, s.height - y);
    final dir = await workDir();
    final out = '${dir.path}/reg_${randomId()}.png';
    final ok = await _run(['-y', '-i', frame, '-vf', 'crop=$w:$h:$x:$y', '-frames:v', '1', out]);
    if (!ok) return null;
    return (out, Rect.fromLTWH(x.toDouble(), y.toDouble(), w.toDouble(), h.toDouble()));
  }

  /// Pone el recorte de una región dentro de un PNG transparente del tamaño completo.
  static Future<String> placeCutout(EditSpec s, String cutPng, Rect pixelRect) async {
    final full = Rect.fromLTWH(0, 0, s.width.toDouble(), s.height.toDouble());
    final img = await loadUiImage(cutPng);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, full);
    canvas.drawImageRect(img, Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()), pixelRect, Paint());
    final image = await recorder.endRecording().toImage(s.width, s.height);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    final dir = await workDir();
    final out = '${dir.path}/place_${randomId()}.png';
    await File(out).writeAsBytes(Uint8List.view(png!.buffer));
    return out;
  }

  static Future<RenderResult> renderSticker(EditSpec s, {void Function(String)? onStep}) async {
    final dir = await workDir();
    final id = randomId();
    final (extraInputs, maskIndex, textIndex) = await _extras(s);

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
      final args = soundArgs(s, audio);
      if (!await _run(args)) throw MediaException('No se pudo preparar el sonido.');
      audioSeconds = await probeDuration(audio);
    }

    return RenderResult(webp: webp, thumb: thumb, audio: audio, bytes: bytes, seconds: s.clipSeconds, audioSeconds: audioSeconds);
  }

  /// Argumentos de FFmpeg para el sonido del sticker (el mismo para la vista
  /// previa y para el sticker final): tramo, velocidad y volumen ya aplicados.
  static List<String> soundArgs(EditSpec s, String out) {
    if (s.audioMode == AudioMode.video) {
      return [
        '-y', '-ss', _n(s.start), '-t', _n(s.end - s.start), '-i', s.source, '-vn',
        '-af', 'atempo=${_n(s.speed.clamp(0.5, 2.0))},volume=${_n(s.volume)}',
        '-t', _n(WaLimits.maxSoundSeconds), '-c:a', 'aac', '-b:a', '96k', out,
      ];
    }
    final src = s.audioSource;
    if (src == null) throw MediaException('Falta elegir o grabar el sonido.');
    return [
      '-y', '-ss', _n(s.audioStart), '-i', src, '-vn',
      '-af', '${s.audioSpeed != 1 ? 'atempo=${_n(s.audioSpeed.clamp(0.5, 2.0))},' : ''}volume=${_n(s.volume)}',
      '-t', _n(WaLimits.maxSoundSeconds), '-c:a', 'aac', '-b:a', '96k', out,
    ];
  }

  /// Sonido de la vista previa: exactamente lo que va a sonar en el sticker.
  static Future<String?> renderSoundPreview(EditSpec s) async {
    if (s.audioMode == AudioMode.none) return null;
    final dir = await workDir();
    final out = '${dir.path}/ap_${randomId()}.m4a';
    if (!await _run(soundArgs(s, out))) return null;
    return await File(out).exists() ? out : null;
  }

  /// Forma de onda de un audio (o del audio de un video): [bars] valores de 0 a 1
  /// a lo largo de todo el archivo. Lista vacía si no tiene audio.
  static Future<List<double>> waveform(String path, {int bars = 160}) async {
    final dir = await workDir();
    final out = '${dir.path}/wf_${randomId()}.raw';
    final ok = await _run(['-y', '-i', path, '-vn', '-ac', '1', '-ar', '4000', '-f', 's16le', '-acodec', 'pcm_s16le', out]);
    final f = File(out);
    if (!ok || !await f.exists()) return [];
    final bytes = await f.readAsBytes();
    await f.delete();
    final data = ByteData.sublistView(bytes);
    final n = bytes.length ~/ 2;
    if (n < bars) return [];
    final peaks = List<double>.filled(bars, 0);
    final per = n / bars;
    for (var b = 0; b < bars; b++) {
      final from = (b * per).floor(), to = min(n, ((b + 1) * per).floor());
      var peak = 0;
      for (var i = from; i < to; i++) {
        final v = data.getInt16(i * 2, Endian.little).abs();
        if (v > peak) peak = v;
      }
      peaks[b] = peak.toDouble();
    }
    final top = peaks.reduce(max);
    if (top <= 0) return List<double>.filled(bars, 0);
    return [for (final p in peaks) sqrt(p / top)]; // raíz: que lo bajito también se vea
  }

  /// Argumentos de FFmpeg para el sonido que se le manda a WhatsApp, con la
  /// receta oficial (github.com/WhatsApp/stickers, «Sticker sounds»): mono,
  /// volumen normalizado, Opus en Ogg sin huecos de tiempo, o AAC en .m4a sin
  /// lista de edición si Opus no está disponible.
  static List<String> waSoundArgs(String input, String output, {required bool opus}) => [
        // Se corta un poco antes de 10 s: los codificadores agregan unos milisegundos.
        '-y', '-i', input, '-vn', '-ac', '1', '-t', _n(WaLimits.waSoundMaxSeconds - 0.2),
        if (opus) ...[
          '-af', 'loudnorm,aresample=48000:async=1:first_pts=0',
          '-c:a', 'libopus', '-b:a', '32k',
        ] else ...[
          '-af', 'loudnorm',
          '-c:a', 'aac', '-b:a', '64k', '-use_editlist', '0',
        ],
        '-map_metadata', '-1', output,
      ];

  /// Crea el sonido para WhatsApp junto a [input] y devuelve el nombre del
  /// archivo (sin carpeta), o null si no se pudo hacer uno válido. Si sale
  /// null el sticker se manda sin sonido: un sonido malo haría que WhatsApp
  /// rechace el paquete entero.
  static Future<String?> makeWhatsAppSound(String input, String folder, String id) async {
    for (final opus in [true, false]) {
      final name = '${id}_wa.${opus ? 'opus' : 'm4a'}';
      final out = '$folder/$name';
      if (!await _run(waSoundArgs(input, out, opus: opus))) continue;
      final f = File(out);
      final bytes = await f.exists() ? await f.length() : 0;
      final secs = await probeDuration(out);
      if (bytes > 0 && bytes <= WaLimits.waSoundMaxBytes && secs > 0 && secs <= WaLimits.waSoundMaxSeconds) {
        return name;
      }
      if (await f.exists()) await f.delete();
    }
    return null;
  }

  /// Diagnóstico: volumen medio (dB) del audio de un archivo, o el error de FFmpeg.
  static Future<String> volumeReport(String path) async {
    final session = await FFmpegKit.executeWithArguments(['-hide_banner', '-i', path, '-vn', '-af', 'volumedetect', '-f', 'null', '-']);
    final out = await session.getOutput() ?? '';
    final rc = await session.getReturnCode();
    final mean = RegExp(r'mean_volume: (-?[\d.]+) dB').firstMatch(out)?.group(1);
    final maxV = RegExp(r'max_volume: (-?[\d.]+) dB').firstMatch(out)?.group(1);
    if (mean != null) return 'medio $mean dB, máximo $maxV dB';
    final tail = out.trim().split('\n').where((l) => l.trim().isNotEmpty).toList();
    return 'sin audio (código ${rc?.getValue()}): ${tail.isEmpty ? '' : tail.sublist(max(0, tail.length - 3)).join(' | ')}';
  }

  /// Diagnóstico: códec, canales y duración de un archivo de audio.
  static Future<String> audioInfo(String path) async {
    final s = await FFprobeKit.getMediaInformation(path);
    final mi = s.getMediaInformation();
    if (mi == null) return 'no se pudo leer';
    final st = (mi.getStreams()).where((e) => e.getType() == 'audio').toList();
    final a = st.isEmpty ? 'sin pista de audio' : '${st.first.getCodec()} ${st.first.getSampleRate()} Hz ${st.first.getChannelLayout()}';
    return '$a, ${mi.getDuration()} s, ${await File(path).length()} bytes';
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
