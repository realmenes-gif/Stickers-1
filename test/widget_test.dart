import 'package:flutter_test/flutter_test.dart';
import 'package:stickerlab/media.dart';
import 'package:stickerlab/models.dart';

void main() {
  test('Los paquetes necesitan 3 stickers para WhatsApp', () {
    final p = StickerPack(id: 'sl_test', name: 'Prueba', publisher: 'Yo', tray: 'tray.png');
    expect(p.readyForWhatsApp, isFalse);
    expect(p.missing, 3);
  });

  test('Detecta imágenes por extensión', () {
    expect(Media.isImagePath('/a/b/foto.PNG'), isTrue);
    expect(Media.isImagePath('/a/b/video.mkv'), isFalse);
  });

  test('El recorte respeta la velocidad', () {
    final s = EditSpec(source: 'x.mp4', isImage: false, duration: 20, hasAudio: true)
      ..start = 2
      ..end = 8
      ..speed = 2;
    expect(s.clipSeconds, 3);
  });
}
