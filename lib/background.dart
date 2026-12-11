import 'package:flutter/services.dart';

import 'media.dart';

/// Detección automática del contorno (quitar fondo) con el detector del teléfono:
/// ML Kit en Android y Vision en iOS 17 o más nuevo. Todo pasa en el teléfono.
class BackgroundRemover {
  static const _channel = MethodChannel('stickerlab/tools');

  /// Devuelve un PNG del mismo tamaño que [imagePath], con fondo transparente.
  static Future<String> cutout(String imagePath) async {
    final dir = await Media.workDir();
    final out = '${dir.path}/cut_${randomId()}.png';
    try {
      final r = await _channel
          .invokeMethod<String>('removeBackground', {'path': imagePath, 'out': out})
          .timeout(const Duration(minutes: 3), onTimeout: () => throw MediaException(
              'La descarga del detector está tardando. Revisá la conexión a internet y probá de nuevo.'));
      if (r == null) throw MediaException('No se encontró nada que recortar. Ajustalo con el pincel.');
      return r;
    } on PlatformException catch (e) {
      switch (e.code) {
        case 'install_failed':
          throw MediaException('No se pudo descargar el detector de contornos${e.message == null ? '' : ' (${e.message})'}. Revisá que Google Play esté actualizado y que haya internet.');
        case 'downloading':
          throw MediaException('El teléfono está descargando el detector de contornos. Conectate a internet y probá de nuevo en un minuto.');
        case 'unsupported':
          throw MediaException('Este teléfono no tiene detector automático (en iPhone hace falta iOS 17). Usá el pincel o el lazo.');
        case 'empty':
          throw MediaException('No se encontró nada que recortar. Ajustalo con el pincel.');
        default:
          throw MediaException('No se pudo detectar el contorno${e.message == null ? '' : ': ${e.message}'}.');
      }
    }
  }
}
