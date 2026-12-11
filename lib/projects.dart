import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'media.dart';

/// Editar stickers: los de WhatsApp (o cualquier WebP) y los hechos en la app.
///
/// Cada sticker nuevo guarda su «proyecto»: el tramo original, la máscara del
/// contorno y todos los ajustes. Así al volver a editarlo se puede cambiar el
/// recorte, el texto o el borde sin que queden «pegados» en la imagen.
class Projects {
  /// Prepara un WebP (fijo o animado) para editarlo. Flutter lo decodifica
  /// cuadro por cuadro y se arma una copia que conserva la transparencia.
  static Future<EditSpec> fromWebp(String path) async {
    final codec = await ui.instantiateImageCodec(await File(path).readAsBytes());
    final dir = await Media.workDir();
    final id = randomId();

    if (codec.frameCount <= 1) {
      final frame = await codec.getNextFrame();
      final png = await frame.image.toByteData(format: ui.ImageByteFormat.png);
      final out = '${dir.path}/wp_$id.png';
      await File(out).writeAsBytes(Uint8List.view(png!.buffer));
      return EditSpec(source: out, isImage: true, duration: 1, hasAudio: false, width: frame.image.width, height: frame.image.height)
        ..start = 0
        ..end = 1;
    }

    // Animado: cada cuadro a PNG con su duración, y una lista para FFmpeg.
    final frames = Directory('${dir.path}/wp_$id');
    await frames.create(recursive: true);
    final list = StringBuffer('ffconcat version 1.0\n');
    var w = 0, h = 0;
    String? last;
    for (var i = 0; i < codec.frameCount; i++) {
      final frame = await codec.getNextFrame();
      w = frame.image.width;
      h = frame.image.height;
      final png = await frame.image.toByteData(format: ui.ImageByteFormat.png);
      final name = 'f_${i.toString().padLeft(4, '0')}.png';
      await File('${frames.path}/$name').writeAsBytes(Uint8List.view(png!.buffer));
      final ms = frame.duration.inMilliseconds <= 0 ? 100 : frame.duration.inMilliseconds;
      list.write("file '$name'\nduration ${(ms / 1000).toStringAsFixed(3)}\n");
      last = name;
    }
    list.write("file '$last'\n"); // FFmpeg necesita repetir el último para respetar su duración
    final listFile = '${frames.path}/lista.txt';
    await File(listFile).writeAsString(list.toString());

    // Copia con transparencia (para crear el sticker) y otra liviana para ver en pantalla.
    final alpha = '${dir.path}/wp_$id.mov';
    final ok = await Media.runFfmpeg(['-y', '-f', 'concat', '-safe', '0', '-i', listFile, '-fps_mode', 'passthrough', '-c:v', 'png', '-pix_fmt', 'rgba', alpha]);
    if (!ok) throw MediaException('No se pudo leer ese sticker.');
    final preview = await _previewOf(alpha);
    final duration = await Media.probeDuration(alpha);
    return EditSpec(source: preview, isImage: false, duration: duration, hasAudio: false, width: w, height: h)
      ..renderSource = alpha
      ..start = 0
      ..end = duration.clamp(0.3, WaLimits.maxAnimationSeconds);
  }

  static Future<String> _previewOf(String alphaVideo) async {
    final dir = await Media.workDir();
    final out = '${dir.path}/pv_${randomId()}.mp4';
    final ok = await Media.runFfmpeg([
      '-y', '-i', alphaVideo,
      '-vf', "scale='trunc(iw/2)*2':'trunc(ih/2)*2',format=yuv420p",
      '-c:v', 'libx264', '-preset', 'ultrafast', '-crf', '20', out,
    ]);
    if (!ok) throw MediaException('No se pudo preparar la vista previa.');
    return out;
  }

  /// Guarda el proyecto del sticker [id] en [dir]. Devuelve los datos para library.json.
  static Future<Map<String, dynamic>> save(EditSpec s, Directory dir, String id, {String? finalAudio}) async {
    final files = <String, String>{};
    double start = s.start, end = s.end;

    if (s.isImage) {
      final name = '${id}_src.png';
      await File(s.source).copy('${dir.path}/$name');
      files['source'] = name;
    } else if (s.renderSource != null) {
      final name = '${id}_src.mov';
      await File(s.renderSource!).copy('${dir.path}/$name');
      files['render'] = name;
    } else {
      // Solo el tramo elegido, para no guardar el video entero.
      final name = '${id}_src.mp4';
      final ok = await Media.runFfmpeg([
        '-y', '-ss', s.start.toStringAsFixed(3), '-t', (s.end - s.start).toStringAsFixed(3), '-i', s.source,
        '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '20', '-pix_fmt', 'yuv420p', '-c:a', 'aac', '-b:a', '128k',
        '${dir.path}/$name',
      ]);
      if (ok) {
        files['source'] = name;
        end = await Media.probeDuration('${dir.path}/$name');
        start = 0;
      }
    }
    if (s.maskBase != null) {
      final name = '${id}_mask.png';
      await File(s.maskBase!).copy('${dir.path}/$name');
      files['mask'] = name;
    }
    if (finalAudio != null && s.audioMode != AudioMode.video) {
      final name = '${id}_aud.m4a';
      await File(finalAudio).copy('${dir.path}/$name');
      files['audio'] = name;
    }

    return {
      'files': files,
      'isImage': s.isImage,
      'width': s.width,
      'height': s.height,
      'hasAudio': s.hasAudio,
      'start': start,
      'end': end,
      'speed': s.speed,
      'crop': s.cropShape.name,
      'cropRect': [s.cropX, s.cropY, s.cropW, s.cropH],
      'strokes': [
        for (final st in s.maskStrokes)
          {'add': st.add, 'lasso': st.lasso, 'radius': st.radius, 'points': [for (final p in st.points) [p.dx, p.dy]]},
      ],
      'text': s.text,
      'textColor': s.textColor.toARGB32(),
      'border': s.borderStyle.name,
      'borderColor': s.borderColor.toARGB32(),
      'borderWidth': s.borderWidth,
      'borderInside': s.borderInside,
      'audioMode': s.audioMode.name,
      'volume': s.volume,
      'loopAudio': s.loopAudio,
    };
  }

  /// Archivos del proyecto (para borrarlos o moverlos junto con el sticker).
  static List<String> filesOf(Map<String, dynamic>? project) =>
      project == null ? const [] : ((project['files'] as Map?) ?? const {}).values.cast<String>().toList();

  /// Abre un proyecto guardado para seguir editándolo.
  static Future<EditSpec> open(Map<String, dynamic> j, Directory dir) async {
    final files = Map<String, String>.from((j['files'] as Map?) ?? const {});
    String path(String key) => '${dir.path}/${files[key]}';
    final isImage = j['isImage'] as bool? ?? false;

    // Se trabaja sobre copias, para no tocar el sticker guardado hasta confirmar.
    final work = await Media.workDir();
    Future<String> copy(String key) async {
      final src = path(key);
      final out = '${work.path}/pj_${randomId()}_${files[key]}';
      await File(src).copy(out);
      return out;
    }

    late final EditSpec s;
    if (isImage) {
      s = EditSpec(source: await copy('source'), isImage: true, duration: 1, hasAudio: false,
          width: j['width'] as int? ?? 0, height: j['height'] as int? ?? 0);
    } else if (files['render'] != null) {
      final render = await copy('render');
      s = EditSpec(source: await _previewOf(render), isImage: false, duration: await Media.probeDuration(render),
          hasAudio: false, width: j['width'] as int? ?? 0, height: j['height'] as int? ?? 0)
        ..renderSource = render;
    } else {
      final src = await copy('source');
      s = EditSpec(source: src, isImage: false, duration: await Media.probeDuration(src),
          hasAudio: await Media.probeHasAudio(src), width: j['width'] as int? ?? 0, height: j['height'] as int? ?? 0);
    }

    double d(String k, double def) => ((j[k] as num?) ?? def).toDouble();
    s.start = d('start', 0);
    s.end = d('end', s.duration);
    s.speed = d('speed', 1);
    s.cropShape = CropShape.values.firstWhere((e) => e.name == j['crop'], orElse: () => CropShape.none);
    final rect = (j['cropRect'] as List?)?.map((e) => (e as num).toDouble()).toList();
    if (rect != null && rect.length == 4) {
      s.cropX = rect[0];
      s.cropY = rect[1];
      s.cropW = rect[2];
      s.cropH = rect[3];
    }
    if (files['mask'] != null) s.maskBase = await copy('mask');
    for (final st in (j['strokes'] as List? ?? const [])) {
      final m = Map<String, dynamic>.from(st as Map);
      s.maskStrokes.add(MaskStroke(
        add: m['add'] as bool,
        lasso: m['lasso'] as bool,
        radius: (m['radius'] as num).toDouble(),
        points: [for (final p in (m['points'] as List)) Offset(((p as List)[0] as num).toDouble(), (p[1] as num).toDouble())],
      ));
    }
    s.text = j['text'] as String? ?? '';
    s.textColor = Color(j['textColor'] as int? ?? 0xFFFFFFFF);
    s.borderStyle = OutlineStyle.values.firstWhere((e) => e.name == j['border'], orElse: () => OutlineStyle.none);
    s.borderColor = Color(j['borderColor'] as int? ?? 0xFFFFFFFF);
    s.borderWidth = d('borderWidth', 12);
    s.borderInside = j['borderInside'] as bool? ?? false;
    s.volume = d('volume', 1);
    s.loopAudio = j['loopAudio'] as bool? ?? true;
    final mode = AudioMode.values.firstWhere((e) => e.name == j['audioMode'], orElse: () => AudioMode.none);
    if (mode == AudioMode.video && s.hasAudio) {
      s.audioMode = AudioMode.video;
    } else if (files['audio'] != null) {
      s.audioMode = AudioMode.file;
      s.audioSource = await copy('audio');
      s.audioStart = 0;
      s.audioDuration = await Media.probeDuration(s.audioSource!);
      s.volume = 1; // el sonido guardado ya tiene el volumen aplicado
    }
    return s;
  }
}
