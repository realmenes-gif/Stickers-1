import 'dart:collection';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:opencv_dart/opencv_dart.dart' as cv;

import 'media.dart';

/// «Mejorar con lo marcado»: GrabCut (OpenCV) usando lo que la persona marcó.
///
/// - Lo marcado con «Agregar» es «probablemente lo que quiero».
/// - Lo que está cerca de lo marcado es «probablemente fondo».
/// - Lo lejano y lo marcado con «Quitar» es fondo seguro.
/// GrabCut aprende los colores de cada lado y busca el borde exacto entre los dos,
/// así que no importa si el pincel se pasó un poco.
class MarkRefiner {
  static const _maxSide = 480; // se trabaja más chico para que sea rápido

  // Códigos de GrabCut.
  static const _bgd = 0, _fgd = 1, _prBgd = 2, _prFgd = 3;

  /// Automático sin marcas: lo del centro es «probablemente lo que quiero» y las
  /// orillas son fondo. Sirve cuando el detector del teléfono agarra todo (por
  /// ejemplo un escudo sobre una camiseta).
  static Future<String> auto(EditSpec s, String framePng) => _run(s, framePng, centered: true);

  /// Devuelve un PNG del tamaño de [EditSpec.source] con fondo transparente.
  static Future<String> refine(EditSpec s, String framePng) => _run(s, framePng, centered: false);

  /// Qué parte de la imagen queda visible en un recorte (0 a 1).
  static Future<double> coverage(String cutoutPng) async {
    final img = await loadUiImage(cutoutPng);
    final data = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
    var on = 0;
    for (var i = 3; i < data.length; i += 4) {
      if (data[i] > 127) on++;
    }
    return on / (img.width * img.height);
  }

  static Future<String> _run(EditSpec s, String framePng, {required bool centered}) async {
    final frame = await loadUiImage(framePng);
    final scale = min(1.0, _maxSide / max(frame.width, frame.height));
    final w = max(8, (frame.width * scale).round());
    final h = max(8, (frame.height * scale).round());

    final rgba = await _pixels(frame, w, h);
    final trimap = centered ? _centeredTrimap(w, h) : await _trimap(s, w, h);
    if (!trimap.contains(_prFgd) && !trimap.contains(_fgd)) {
      throw MediaException('Marcá con «Agregar» lo que querés dejar.');
    }

    final fg = await Isolate.run(() => _grabCut(rgba, trimap, w, h));
    if (!fg.contains(255)) {
      throw MediaException('No se encontró el borde. Marcá un poco más amplio e intentá de nuevo.');
    }
    return _toFullSizePng(s, fg, w, h);
  }

  static Future<Uint8List> _pixels(ui.Image img, int w, int h) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawImageRect(
      img,
      Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
      Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      Paint()..filterQuality = FilterQuality.medium,
    );
    final small = await recorder.endRecording().toImage(w, h);
    final data = await small.toByteData(format: ui.ImageByteFormat.rawRgba);
    return data!.buffer.asUint8List();
  }

  static Uint8List _centeredTrimap(int w, int h) {
    final out = Uint8List(w * h); // todo fondo
    final mx = (w * 0.06).round(), my = (h * 0.06).round();
    for (var y = my; y < h - my; y++) {
      for (var x = mx; x < w - mx; x++) {
        out[y * w + x] = _prFgd;
      }
    }
    return out;
  }

  /// Dibuja el mapa de GrabCut. Cada código va en el canal rojo (sin suavizado).
  static Future<Uint8List> _trimap(EditSpec s, int w, int h) async {
    final area = Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
    Paint code(int c) => Paint()
      ..color = Color.fromARGB(255, 10 + c * 10, 0, 0)
      ..isAntiAlias = false;

    final adds = s.maskStrokes.where((st) => st.add).toList();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, area);
    canvas.drawRect(area, code(_bgd));

    // Zona de búsqueda: alrededor de lo marcado (o del recorte automático).
    Rect? marked;
    for (final st in adds) {
      final pad = st.lasso ? 0.0 : st.radius * w;
      for (final p in st.points) {
        final r = Rect.fromCenter(center: Offset(p.dx * w, p.dy * h), width: pad * 2 + 1, height: pad * 2 + 1);
        marked = marked == null ? r : marked.expandToInclude(r);
      }
    }
    ui.Image? base;
    if (adds.isEmpty && s.maskBase != null) base = await loadUiImage(s.maskBase!);
    if (marked == null && base == null) return Uint8List(w * h);
    final zone = (marked ?? area).inflate(max(w, h) * 0.08).intersect(area.deflate(2));
    canvas.drawRect(zone, code(_prBgd));

    if (base != null) {
      canvas.drawImageRect(
        base,
        Rect.fromLTWH(0, 0, base.width.toDouble(), base.height.toDouble()),
        area,
        Paint()
          ..colorFilter = ColorFilter.mode(Color.fromARGB(255, 10 + _prFgd * 10, 0, 0), BlendMode.srcIn)
          ..isAntiAlias = false,
      );
    }
    for (final st in s.maskStrokes) {
      st.paintInto(canvas, area, code(st.add ? _prFgd : _bgd));
    }

    final img = await recorder.endRecording().toImage(w, h);
    final data = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
    final out = Uint8List(w * h);
    for (var i = 0; i < w * h; i++) {
      final c = ((data[i * 4] - 10) / 10).round().clamp(0, 3);
      out[i] = c;
    }
    // Un borde de 2 px siempre es fondo, para que GrabCut tenga ejemplos de fondo.
    for (var x = 0; x < w; x++) {
      for (final y in [0, 1, h - 2, h - 1]) {
        out[y * w + x] = _bgd;
      }
    }
    for (var y = 0; y < h; y++) {
      for (final x in [0, 1, w - 2, w - 1]) {
        out[y * w + x] = _bgd;
      }
    }
    return out;
  }

  /// Corre en otro hilo: GrabCut + limpieza. Devuelve 255 = se queda, 0 = fondo.
  static Uint8List _grabCut(Uint8List rgba, Uint8List trimap, int w, int h) {
    final bgr = List<int>.filled(w * h * 3, 0);
    for (var i = 0; i < w * h; i++) {
      bgr[i * 3] = rgba[i * 4 + 2];
      bgr[i * 3 + 1] = rgba[i * 4 + 1];
      bgr[i * 3 + 2] = rgba[i * 4];
    }
    final img = cv.Mat.fromList(h, w, cv.MatType.CV_8UC3, bgr);
    final mask = cv.Mat.fromList(h, w, cv.MatType.CV_8UC1, trimap);
    final bgdModel = cv.Mat.zeros(1, 65, cv.MatType.CV_64FC1);
    final fgdModel = cv.Mat.zeros(1, 65, cv.MatType.CV_64FC1);
    final (result, _, _) = cv.grabCut(img, mask, cv.Rect(0, 0, w, h), bgdModel, fgdModel, 5, mode: cv.GC_INIT_WITH_MASK);
    final codes = Uint8List.fromList(result.data);
    img.dispose();
    mask.dispose();
    bgdModel.dispose();
    fgdModel.dispose();

    final fg = Uint8List(w * h);
    for (var i = 0; i < w * h; i++) {
      final c = codes[i];
      fg[i] = (c == _fgd || c == _prFgd) ? 255 : 0;
    }
    return _cleanup(fg, w, h);
  }

  /// Deja solo la pieza más grande y rellena los huecos de adentro.
  static Uint8List _cleanup(Uint8List fg, int w, int h) {
    final label = Int32List(w * h);
    var best = 0, bestSize = 0, next = 0;
    final queue = Queue<int>();
    for (var i = 0; i < w * h; i++) {
      if (fg[i] == 0 || label[i] != 0) continue;
      next++;
      var size = 0;
      label[i] = next;
      queue.add(i);
      while (queue.isNotEmpty) {
        final p = queue.removeFirst();
        size++;
        final x = p % w, y = p ~/ w;
        for (final q in [if (x > 0) p - 1, if (x < w - 1) p + 1, if (y > 0) p - w, if (y < h - 1) p + w]) {
          if (fg[q] != 0 && label[q] == 0) {
            label[q] = next;
            queue.add(q);
          }
        }
      }
      if (size > bestSize) {
        bestSize = size;
        best = next;
      }
    }
    final out = Uint8List(w * h);
    for (var i = 0; i < w * h; i++) {
      out[i] = label[i] == best ? 255 : 0;
    }
    // Huecos: todo lo que no se alcanza desde el borde por el fondo, es parte de la pieza.
    final outside = Uint8List(w * h);
    for (var x = 0; x < w; x++) {
      for (final y in [0, h - 1]) {
        final i = y * w + x;
        if (out[i] == 0 && outside[i] == 0) {
          outside[i] = 1;
          queue.add(i);
        }
      }
    }
    for (var y = 0; y < h; y++) {
      for (final x in [0, w - 1]) {
        final i = y * w + x;
        if (out[i] == 0 && outside[i] == 0) {
          outside[i] = 1;
          queue.add(i);
        }
      }
    }
    while (queue.isNotEmpty) {
      final p = queue.removeFirst();
      final x = p % w, y = p ~/ w;
      for (final q in [if (x > 0) p - 1, if (x < w - 1) p + 1, if (y > 0) p - w, if (y < h - 1) p + w]) {
        if (out[q] == 0 && outside[q] == 0) {
          outside[q] = 1;
          queue.add(q);
        }
      }
    }
    for (var i = 0; i < w * h; i++) {
      if (outside[i] == 0) out[i] = 255;
    }
    return out;
  }

  /// Agranda la máscara al tamaño real (con borde suave) y la guarda como PNG.
  static Future<String> _toFullSizePng(EditSpec s, Uint8List fg, int w, int h) async {
    final rgba = Uint8List(w * h * 4);
    for (var i = 0; i < w * h; i++) {
      rgba[i * 4] = 255;
      rgba[i * 4 + 1] = 255;
      rgba[i * 4 + 2] = 255;
      rgba[i * 4 + 3] = fg[i];
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(rgba);
    final descriptor = ui.ImageDescriptor.raw(buffer, width: w, height: h, pixelFormat: ui.PixelFormat.rgba8888);
    final codec = await descriptor.instantiateCodec();
    final small = (await codec.getNextFrame()).image;

    final full = Rect.fromLTWH(0, 0, s.width.toDouble(), s.height.toDouble());
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, full);
    canvas.drawImageRect(small, Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), full, Paint()..filterQuality = FilterQuality.high);
    final image = await recorder.endRecording().toImage(s.width, s.height);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    final dir = await Media.workDir();
    final out = '${dir.path}/gc_${randomId()}.png';
    await File(out).writeAsBytes(png!.buffer.asUint8List());
    return out;
  }
}
