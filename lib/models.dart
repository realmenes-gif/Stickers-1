import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'media.dart';
import 'projects.dart';

class StickerItem {
  StickerItem({
    required this.id,
    required this.file,
    required this.thumb,
    this.audio,
    this.waSound,
    required this.emojis,
    required this.group,
    this.loopAudio = true,
    this.seconds = 0,
    this.project,
  });

  final String id;
  final String file; // <id>.webp, lo que se manda a WhatsApp
  final String thumb; // <id>.png, miniatura fija
  final String? audio; // <id>.m4a, sonido del sticker (el que suena en la app)
  /// <id>_wa.opus (o .m4a): el mismo sonido con el formato que pide WhatsApp.
  /// Se crea al mandar el paquete (Library.repairForWhatsApp).
  String? waSound;
  List<String> emojis;
  String group;
  bool loopAudio;
  double seconds;
  /// Ajustes y archivos originales para volver a editarlo (ver projects.dart).
  Map<String, dynamic>? project;

  /// Todos los archivos del sticker dentro de la carpeta del paquete.
  List<String> get allFiles => [file, thumb, if (audio != null) audio!, if (waSound != null) waSound!, ...Projects.filesOf(project)];

  Map<String, dynamic> toJson() => {
        'id': id,
        'file': file,
        'thumb': thumb,
        'audio': audio,
        'waSound': waSound,
        'emojis': emojis,
        'group': group,
        'loopAudio': loopAudio,
        'seconds': seconds,
        'project': project,
      };

  factory StickerItem.fromJson(Map<String, dynamic> j) => StickerItem(
        id: j['id'] as String,
        file: j['file'] as String,
        thumb: j['thumb'] as String,
        audio: j['audio'] as String?,
        waSound: j['waSound'] as String?,
        emojis: (j['emojis'] as List? ?? const []).cast<String>(),
        group: (j['group'] as String?) ?? '',
        loopAudio: (j['loopAudio'] as bool?) ?? true,
        seconds: ((j['seconds'] as num?) ?? 0).toDouble(),
        project: j['project'] == null ? null : Map<String, dynamic>.from(j['project'] as Map),
      );
}

class StickerPack {
  StickerPack({
    required this.id,
    required this.name,
    required this.publisher,
    this.tray,
    this.imageDataVersion = 1,
    this.sentVersion = 0,
    List<String>? groups,
    List<StickerItem>? stickers,
  })  : groups = groups ?? [],
        stickers = stickers ?? [];

  final String id; // identificador del paquete para WhatsApp
  String name;
  String publisher; // autor
  String? tray; // tray.png
  int imageDataVersion; // se sube cada vez que cambia, para que WhatsApp lo refresque
  int sentVersion; // imageDataVersion la última vez que se mandó a WhatsApp (0 = nunca)
  List<String> groups;
  List<StickerItem> stickers;

  bool get hasSound => stickers.any((s) => s.audio != null);
  bool get sentToWhatsApp => sentVersion > 0;
  /// También cuenta como pendiente un sticker con sonido que todavía no se
  /// mandó con el formato de WhatsApp (paquetes hechos antes de que WhatsApp
  /// aceptara sonidos).
  bool get hasPendingChanges =>
      sentToWhatsApp && (sentVersion != imageDataVersion || stickers.any((s) => s.audio != null && s.waSound == null));
  bool get readyForWhatsApp => stickers.length >= WaLimits.minStickersPerPack && tray != null;
  int get missing => (WaLimits.minStickersPerPack - stickers.length).clamp(0, WaLimits.minStickersPerPack);

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'publisher': publisher,
        'tray': tray,
        'imageDataVersion': imageDataVersion,
        'sentVersion': sentVersion,
        'groups': groups,
        'stickers': stickers.map((s) => s.toJson()).toList(),
      };

  factory StickerPack.fromJson(Map<String, dynamic> j) => StickerPack(
        id: j['id'] as String,
        name: j['name'] as String,
        publisher: (j['publisher'] as String?) ?? '',
        tray: j['tray'] as String?,
        imageDataVersion: (j['imageDataVersion'] as int?) ?? 1,
        sentVersion: (j['sentVersion'] as int?) ?? 0,
        groups: (j['groups'] as List? ?? const []).cast<String>(),
        stickers: (j['stickers'] as List? ?? const [])
            .map((e) => StickerItem.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );
}

/// Biblioteca de paquetes guardada en library.json.
///
/// En Android se guarda en `filesDir/stickerlab`, que es donde la lee
/// StickerContentProvider para entregársela a WhatsApp. No cambiar la ruta sin
/// cambiarla también en el código Kotlin.
class Library extends ChangeNotifier {
  Library._();
  static final Library instance = Library._();

  late Directory root;
  List<StickerPack> packs = [];
  String defaultAuthor = '';
  /// Stickers creados en total (no baja al borrar): para el límite de la versión gratis.
  int stickersMade = 0;
  /// Suscripción Premium activa (lo confirma la tienda al abrir la app).
  bool premium = false;
  /// Premium de prueba, solo en la versión de prueba de GitHub.
  bool testPremium = false;

  File get _file => File('${root.path}/library.json');

  Future<void> load() async {
    final base = await getApplicationSupportDirectory();
    root = Directory('${base.path}/stickerlab');
    await root.create(recursive: true);
    if (await _file.exists()) {
      try {
        final j = jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
        defaultAuthor = (j['defaultAuthor'] as String?) ?? '';
        stickersMade = (j['stickersMade'] as int?) ?? 0;
        premium = (j['premium'] as bool?) ?? false;
        testPremium = (j['testPremium'] as bool?) ?? false;
        packs = (j['packs'] as List? ?? const [])
            .map((e) => StickerPack.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();
        final existing = packs.fold<int>(0, (n, p) => n + p.stickers.length);
        if (existing > stickersMade) stickersMade = existing;
      } catch (e) {
        debugPrint('No se pudo leer library.json: $e');
      }
    }
    notifyListeners();
  }

  Future<void> save() async {
    final tmp = File('${root.path}/library.json.tmp');
    await tmp.writeAsString(jsonEncode({
      'version': 1,
      'defaultAuthor': defaultAuthor,
      'stickersMade': stickersMade,
      'premium': premium,
      'testPremium': testPremium,
      'packs': packs.map((p) => p.toJson()).toList(),
    }));
    await tmp.rename(_file.path);
    notifyListeners();
  }

  Directory packDir(StickerPack p) => Directory('${root.path}/packs/${p.id}');
  File fileOf(StickerPack p, String name) => File('${packDir(p).path}/$name');

  StickerPack? byId(String id) {
    for (final p in packs) {
      if (p.id == id) return p;
    }
    return null;
  }

  Future<StickerPack> createPack(String name, String publisher) async {
    if (packs.length >= WaLimits.maxPacks) {
      throw MediaException('WhatsApp permite hasta ${WaLimits.maxPacks} paquetes por app.');
    }
    final p = StickerPack(id: 'sl_${randomId()}', name: name.trim(), publisher: publisher.trim(), groups: ['General']);
    await packDir(p).create(recursive: true);
    packs.add(p);
    if (publisher.trim().isNotEmpty) defaultAuthor = publisher.trim();
    await save();
    return p;
  }

  Future<void> updatePackInfo(StickerPack p, {String? name, String? publisher}) async {
    if (name != null) p.name = name.trim();
    if (publisher != null) {
      p.publisher = publisher.trim();
      if (p.publisher.isNotEmpty) defaultAuthor = p.publisher;
    }
    p.imageDataVersion++;
    await save();
  }

  Future<void> addGroup(StickerPack p, String group) async {
    final g = group.trim();
    if (g.isEmpty || p.groups.contains(g)) return;
    p.groups.add(g);
    await save();
  }

  Future<StickerItem> addSticker(StickerPack p, RenderResult r,
      {required List<String> emojis, required String group, required bool loopAudio, EditSpec? spec, String? replaceId}) async {
    final replacing = replaceId == null ? null : p.stickers.where((x) => x.id == replaceId).firstOrNull;
    if (replacing == null && p.stickers.length >= WaLimits.maxStickersPerPack) {
      throw MediaException('Este paquete ya tiene ${WaLimits.maxStickersPerPack} stickers, el máximo de WhatsApp. Elegí otro paquete.');
    }
    final dir = packDir(p);
    await dir.create(recursive: true);
    final id = randomId();
    await File(r.webp).copy('${dir.path}/$id.webp');
    await File(r.thumb).copy('${dir.path}/$id.png');
    String? audio;
    if (r.audio != null) {
      audio = '$id.m4a';
      await File(r.audio!).copy('${dir.path}/$audio');
    }
    if (group.isNotEmpty && !p.groups.contains(group)) p.groups.add(group);
    final item = StickerItem(
      id: id,
      file: '$id.webp',
      thumb: '$id.png',
      audio: audio,
      emojis: emojis.isEmpty ? ['😀'] : emojis.take(3).toList(),
      group: group,
      loopAudio: loopAudio,
      seconds: r.seconds,
    );
    if (spec != null) {
      try {
        item.project = await Projects.save(spec, dir, id, finalAudio: r.audio);
      } catch (e) {
        debugPrint('No se pudo guardar el proyecto: $e');
      }
    }
    if (replacing != null) {
      // Mismo lugar en el paquete; se borran los archivos del sticker anterior.
      final index = p.stickers.indexOf(replacing);
      p.stickers[index] = item;
      for (final name in replacing.allFiles) {
        final f = fileOf(p, name);
        if (await f.exists()) await f.delete();
      }
      if (index == 0) await _refreshTray(p);
    } else {
      p.stickers.add(item);
      stickersMade++;
    }
    if (p.tray == null) await _refreshTray(p);
    p.imageDataVersion++;
    await save();
    return item;
  }

  Future<void> _refreshTray(StickerPack p) async {
    if (p.stickers.isEmpty) {
      p.tray = null;
      return;
    }
    final ok = await Media.makeTray(fileOf(p, p.stickers.first.thumb).path, fileOf(p, 'tray.png').path);
    p.tray = ok ? 'tray.png' : null;
  }

  Future<void> removeStickers(StickerPack p, Set<String> ids) async {
    final firstBefore = p.stickers.isEmpty ? null : p.stickers.first.id;
    for (final s in p.stickers.where((s) => ids.contains(s.id)).toList()) {
      for (final name in s.allFiles) {
        final f = fileOf(p, name);
        if (await f.exists()) await f.delete();
      }
      p.stickers.remove(s);
    }
    if (ids.contains(firstBefore)) await _refreshTray(p);
    p.imageDataVersion++;
    await save();
  }

  /// Mueve stickers a otro grupo y, si hace falta, a otro paquete.
  Future<void> moveStickers(StickerPack from, Set<String> ids, StickerPack to, String group) async {
    if (from.id == to.id) {
      for (final s in from.stickers) {
        if (ids.contains(s.id)) s.group = group;
      }
      if (group.isNotEmpty && !from.groups.contains(group)) from.groups.add(group);
      await save();
      return;
    }
    if (to.stickers.length + ids.length > WaLimits.maxStickersPerPack) {
      throw MediaException('No caben: el paquete destino llegaría a más de ${WaLimits.maxStickersPerPack} stickers.');
    }
    final firstBefore = from.stickers.isEmpty ? null : from.stickers.first.id;
    await packDir(to).create(recursive: true);
    for (final s in from.stickers.where((s) => ids.contains(s.id)).toList()) {
      for (final name in s.allFiles) {
        final f = fileOf(from, name);
        if (await f.exists()) await f.rename(fileOf(to, name).path);
      }
      from.stickers.remove(s);
      s.group = group;
      to.stickers.add(s);
    }
    if (group.isNotEmpty && !to.groups.contains(group)) to.groups.add(group);
    if (ids.contains(firstBefore)) await _refreshTray(from);
    if (to.tray == null) await _refreshTray(to);
    from.imageDataVersion++;
    to.imageDataVersion++;
    await save();
  }

  /// Revisa que todos los stickers cumplan con WhatsApp (animados) y arregla los
  /// que no. Devuelve cuántos no se pudieron arreglar.
  Future<int> repairForWhatsApp(StickerPack p) async {
    var changed = false, failed = 0;
    for (final s in p.stickers) {
      final path = fileOf(p, s.file).path;
      if (await Media.isAnimatedWebp(path)) continue;
      if (await Media.ensureAnimated(path)) {
        changed = true;
      } else {
        failed++;
      }
    }
    if (p.tray == null || !await fileOf(p, p.tray!).exists()) {
      await _refreshTray(p);
      changed = true;
    }
    // Sonidos para WhatsApp: se hacen una vez por sticker (también para los
    // stickers viejos que ya tenían sonido guardado).
    for (final s in p.stickers) {
      if (s.audio == null) continue;
      if (s.waSound != null && await fileOf(p, s.waSound!).exists()) continue;
      final src = fileOf(p, s.audio!);
      if (!await src.exists()) continue;
      final name = await Media.makeWhatsAppSound(src.path, packDir(p).path, s.id);
      if (name != s.waSound) {
        s.waSound = name;
        changed = true;
      }
    }
    if (changed) {
      p.imageDataVersion++;
      await save();
    }
    return failed;
  }

  Future<void> setPremium(bool on) async {
    premium = on;
    await save();
  }

  Future<void> setTestPremium(bool on) async {
    testPremium = on;
    await save();
  }

  Future<void> markSent(StickerPack p) async {
    p.sentVersion = p.imageDataVersion;
    await save();
  }

  Future<void> deletePack(StickerPack p) async {
    final d = packDir(p);
    if (await d.exists()) await d.delete(recursive: true);
    packs.remove(p);
    await save();
  }
}
