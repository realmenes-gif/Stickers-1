import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import 'models.dart';

enum SendStatus { added, updated, sent, sentUpdate, cancelled, notInstalled, tooFew, error }

class SendResult {
  SendResult(this.status, [this.detail]);
  final SendStatus status;
  final String? detail;

  String message(StickerPack p) {
    switch (status) {
      case SendStatus.added:
        return 'Listo: «${p.name}» ya está en tus stickers de WhatsApp.';
      case SendStatus.updated:
        return 'Listo: «${p.name}» se actualizó. Abrí WhatsApp y los stickers nuevos aparecen en el mismo paquete (puede tardar unos segundos).';
      case SendStatus.sent:
        return 'Abrimos WhatsApp para agregar «${p.name}».';
      case SendStatus.sentUpdate:
        return 'Abrimos WhatsApp para actualizar «${p.name}» con los stickers nuevos.';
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
/// Sonido: desde dic. 2026 WhatsApp acepta un sonido por sticker (WhatsApp
/// 2.26.48.10+ en Android, 2.26.48.23+ en iOS; las versiones viejas lo ignoran).
/// Android lo lee del ContentProvider (columna sticker_sound_file_name) e iOS lo
/// recibe en el JSON como sound_data.
class WhatsAppStickers {
  /// En iPhone WhatsApp no tiene forma de actualizar un paquete de otra app:
  /// cada envío lo agrega de nuevo (los links de tienda no sirven de llave y
  /// WhatsApp rechaza un link de App Store que no sea de una app publicada).
  static bool get resendDuplicates => Platform.isIOS;
  static const resendTip =
      'En iPhone, WhatsApp puede agregar el paquete otra vez en lugar de actualizarlo. Si te queda repetido, '
      'borrá el viejo en WhatsApp: Stickers › ⚙️/Mis stickers › Editar › quitar el paquete anterior.';

  static const _channel = MethodChannel('stickerlab/whatsapp');

  static Future<SendResult> sendPack(StickerPack p) async {
    if (p.stickers.length < 3) return SendResult(SendStatus.tooFew);
    try {
      final failed = await Library.instance.repairForWhatsApp(p);
      if (failed > 0) {
        return SendResult(SendStatus.error, '$failed sticker${failed == 1 ? '' : 's'} no se pudo preparar. Quitalo y volvé a crearlo');
      }
      if (!p.readyForWhatsApp) return SendResult(SendStatus.tooFew);
      SendResult result;
      if (Platform.isAndroid) {
        final added = await isAdded(p);
        if (added) {
          // Ya estaba: WhatsApp lo vuelve a leer porque cambió image_data_version.
          await _channel.invokeMethod<void>('notifyChanged', {'identifier': p.id});
          result = SendResult(SendStatus.updated);
        } else {
          final r = await _channel.invokeMethod<String>('addPack', {'identifier': p.id, 'name': p.name}) ?? 'error';
          result = _parse(r);
        }
      } else if (Platform.isIOS) {
        // En iPhone se manda otra vez completo; WhatsApp reemplaza el paquete del mismo identificador.
        final json = await _iosPayload(p);
        final r = await _channel.invokeMethod<String>('sendToWhatsApp', {'json': json}) ?? 'error';
        result = _parse(r);
        if (result.status == SendStatus.sent && p.sentToWhatsApp) result = SendResult(SendStatus.sentUpdate);
      } else {
        return SendResult(SendStatus.error, 'plataforma no soportada');
      }
      if ({SendStatus.added, SendStatus.updated, SendStatus.sent, SendStatus.sentUpdate}.contains(result.status)) {
        await Library.instance.markSent(p);
      }
      return result;
    } on PlatformException catch (e) {
      return SendResult(SendStatus.error, e.message);
    }
  }

  /// En Android pregunta a WhatsApp si ya tiene el paquete; en iPhone no se
  /// puede preguntar, así que se usa lo que recuerda la app.
  static Future<bool> isAdded(StickerPack p) async {
    if (Platform.isAndroid) {
      try {
        return await _channel.invokeMethod<bool>('isPackAdded', {'identifier': p.id}) ?? p.sentToWhatsApp;
      } on PlatformException {
        return p.sentToWhatsApp;
      }
    }
    return p.sentToWhatsApp;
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
      final entry = <String, dynamic>{'image_data': base64Encode(bytes), 'emojis': s.emojis};
      final snd = s.waSound == null ? null : lib.fileOf(p, s.waSound!);
      if (snd != null && await snd.exists()) entry['sound_data'] = base64Encode(await snd.readAsBytes());
      stickers.add(entry);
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
