import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import 'models.dart';

enum SendStatus { added, updated, sent, cancelled, notInstalled, tooFew, error }

class SendResult {
  SendResult(this.status, [this.detail]);
  final SendStatus status;
  final String? detail;

  String message(StickerPack p) {
    switch (status) {
      case SendStatus.added:
        return 'Listo: «${p.name}» ya está en tus stickers de WhatsApp.';
      case SendStatus.updated:
        return 'Listo: «${p.name}» se actualizó en WhatsApp. Puede tardar unos segundos en aparecer.';
      case SendStatus.sent:
        return 'Abrimos WhatsApp para agregar «${p.name}».';
      case SendStatus.cancelled:
        return 'No se agregó el paquete.';
      case SendStatus.notInstalled:
        return 'No encontramos WhatsApp en este teléfono.';
      case SendStatus.tooFew:
        return 'WhatsApp pide al menos 3 stickers por paquete. Te faltan ${p.missing}.';
      case SendStatus.error:
        return 'WhatsApp no aceptó el paquete${detail == null ? '. Probá de nuevo; si sigue, avisanos qué stickers tiene' : ': $detail'}.';
    }
  }
}

/// Puente con el código nativo (MainActivity.kt / AppDelegate.swift).
///
/// Android: WhatsApp lee los stickers desde StickerContentProvider y aquí solo se
/// lanza la pantalla de confirmación. iOS: se pasa el paquete completo por el
/// portapapeles, como pide la integración oficial de WhatsApp.
///
/// El sonido NO se manda todavía: WhatsApp aún no tiene API de stickers con sonido
/// para apps de terceros. Cuando la publique, se agrega aquí.
class WhatsAppStickers {
  static const _channel = MethodChannel('stickerlab/whatsapp');

  static Future<SendResult> sendPack(StickerPack p) async {
    if (p.stickers.length < 3) return SendResult(SendStatus.tooFew);
    try {
      final failed = await Library.instance.repairForWhatsApp(p);
      if (failed > 0) {
        return SendResult(SendStatus.error, '$failed sticker${failed == 1 ? '' : 's'} no se pudo preparar. Quitalo y volvé a crearlo');
      }
      if (!p.readyForWhatsApp) return SendResult(SendStatus.tooFew);
      if (Platform.isAndroid) {
        final added = await _channel.invokeMethod<bool>('isPackAdded', {'identifier': p.id}) ?? false;
        if (added) return SendResult(SendStatus.updated);
        final r = await _channel.invokeMethod<String>('addPack', {'identifier': p.id, 'name': p.name}) ?? 'error';
        return _parse(r);
      }
      if (Platform.isIOS) {
        final json = await _iosPayload(p);
        final r = await _channel.invokeMethod<String>('sendToWhatsApp', {'json': json}) ?? 'error';
        return _parse(r);
      }
      return SendResult(SendStatus.error, 'plataforma no soportada');
    } on PlatformException catch (e) {
      return SendResult(SendStatus.error, e.message);
    }
  }

  static SendResult _parse(String r) {
    if (r == 'added') return SendResult(SendStatus.added);
    if (r == 'sent') return SendResult(SendStatus.sent);
    if (r == 'cancelled') return SendResult(SendStatus.cancelled);
    if (r == 'not_installed') return SendResult(SendStatus.notInstalled);
    if (r.startsWith('error:')) {
      final detail = r.substring(6);
      // WhatsApp devuelve códigos técnicos en inglés; no le sirven a la persona.
      final technical = detail.contains('/') || detail.contains('handle') || detail.isEmpty;
      return SendResult(SendStatus.error, technical ? null : detail);
    }
    return SendResult(SendStatus.error);
  }

  static Future<Uint8List> _iosPayload(StickerPack p) async {
    final lib = Library.instance;
    final tray = await lib.fileOf(p, p.tray!).readAsBytes();
    final stickers = <Map<String, dynamic>>[];
    for (final s in p.stickers) {
      final bytes = await lib.fileOf(p, s.file).readAsBytes();
      stickers.add({'image_data': base64Encode(bytes), 'emojis': s.emojis});
    }
    final map = {
      'identifier': p.id,
      'name': p.name,
      'publisher': p.publisher.isEmpty ? 'StickerLab' : p.publisher,
      'tray_image': base64Encode(tray),
      'animated_sticker_pack': true,
      'stickers': stickers,
    };
    return Uint8List.fromList(utf8.encode(jsonEncode(map)));
  }
}
