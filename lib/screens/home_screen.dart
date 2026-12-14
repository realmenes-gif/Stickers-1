import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../media.dart';
import '../models.dart';
import '../premium.dart';
import '../projects.dart';
import 'premium_screen.dart';
import '../theme.dart';
import '../tiktok.dart';
import '../updates.dart';
import '../widgets.dart';
import 'editor_screen.dart';
import 'pack_screen.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  static Future<void> startFrom(BuildContext context, Future<String?> Function() pick) async {
    final pm = Premium.instance;
    if (!pm.canCreateSticker &&
        !await askForPremium(context, 'Ya usaste los ${Premium.freeTotalStickers} stickers de la versión gratis. Con Premium creás todos los que quieras.')) {
      return;
    }
    if (!context.mounted) return;
    String? path;
    try {
      path = await pick();
    } catch (e) {
      if (context.mounted) {
        showMessage(context, e is Exception ? e.toString().replaceFirst('Exception: ', '') : 'No se pudo abrir el archivo: $e');
      }
      return;
    }
    if (path == null || !context.mounted) return;

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(children: [CircularProgressIndicator(), SizedBox(width: 20), Expanded(child: Text('Preparando el archivo…'))]),
        ),
      ),
    );
    try {
      // Los WebP (como los stickers de WhatsApp) pueden ser animados: se leen aparte.
      final spec = path.toLowerCase().endsWith('.webp') ? await Projects.fromWebp(path) : await Media.prepareSource(path);
      if (!context.mounted) return;
      Navigator.of(context).pop();
      if (!spec.isImage && !pm.canUseVideo) {
        final ok = await askForPremium(context,
            'En el segundo paquete gratis los stickers son con fotos e imágenes. Los stickers animados (videos, GIF y stickers animados) son Premium.');
        if (!ok || !context.mounted) return;
      }
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => EditorScreen(spec: spec)));
    } catch (e) {
      if (!context.mounted) return;
      Navigator.of(context).pop();
      showMessage(context, e.toString());
    }
  }

  /// TikTok (solo IPA personal): pide el link, baja el video y lo devuelve.
  static Future<String?> _pickTikTok(BuildContext context) async {
    final clip = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    if (!context.mounted) return null;
    final ctrl = TextEditingController(text: TikTok.findLink(clip) ?? '');
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Video de TikTok'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('En TikTok tocá Compartir › Copiar enlace y pegalo aquí. Después elegís el pedazo del video.'),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              autofocus: ctrl.text.isEmpty,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(hintText: 'https://vm.tiktok.com/…', border: OutlineInputBorder()),
              onSubmitted: (v) => Navigator.pop(ctx, v),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('Bajar video')),
        ],
      ),
    );
    if (text == null || !context.mounted) return null;
    final link = TikTok.findLink(text);
    if (link == null) throw Exception('Ese no parece un link de TikTok.');
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(children: [CircularProgressIndicator(), SizedBox(width: 20), Expanded(child: Text('Bajando el video de TikTok…'))]),
        ),
      ),
    );
    try {
      return await TikTok.download(link);
    } finally {
      if (context.mounted) Navigator.of(context).pop();
    }
  }

  /// Galería: fotos, GIF y videos.
  static Future<String?> _pickGallery() async {
    final f = await FilePicker.pickFile(type: FileType.media);
    return f?.path;
  }

  /// Cámara: pregunta si es foto o video.
  static Future<String?> _pickCamera(BuildContext context) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Tomar foto'),
              onTap: () => Navigator.pop(ctx, 'foto'),
            ),
            ListTile(
              leading: const Icon(Icons.videocam_outlined),
              title: const Text('Grabar video'),
              onTap: () => Navigator.pop(ctx, 'video'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (choice == null) return null;
    final picker = ImagePicker();
    final x = choice == 'foto'
        ? await picker.pickImage(source: ImageSource.camera)
        : await picker.pickVideo(source: ImageSource.camera, maxDuration: const Duration(seconds: 30));
    return x?.path;
  }

  /// Editar un sticker de WhatsApp (o cualquier .webp). En Android, WhatsApp los
  /// guarda en Android/media/com.whatsapp/WhatsApp/Media/WhatsApp Stickers.
  static Future<void> _editWhatsAppSticker(BuildContext context) async {
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Editar un sticker'),
        content: Text(
          Platform.isAndroid
              ? 'Elegí el sticker (.webp). Los que recibiste en WhatsApp están en:\n\n'
                  'Android › media › com.whatsapp › WhatsApp › Media › WhatsApp Stickers\n\n'
                  'Si no ves la carpeta, en el selector tocá ⋮ y «Mostrar almacenamiento interno».'
              : 'Elegí el sticker (.webp) desde Archivos. Para los de WhatsApp, primero guardalos o compartilos como archivo.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Elegir sticker')),
        ],
      ),
    );
    if (go != true || !context.mounted) return;
    await startFrom(context, () async {
      final f = await FilePicker.pickFile(type: FileType.any);
      return f?.path;
    });
  }

  /// Archivo: cualquier archivo del teléfono (AVI, MKV, GIF, PNG, HEIC…). FFmpeg decide si lo puede leer.
  static Future<String?> _pickAnyFile() async {
    final f = await FilePicker.pickFile(type: FileType.any);
    return f?.path;
  }

  @override
  Widget build(BuildContext context) {
    final c = SLColors.of(context);
    return Scaffold(
      body: SafeArea(
        child: ListenableBuilder(
          listenable: Library.instance,
          builder: (context, _) {
            final packs = Library.instance.packs;
            return ListView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
              children: [
                const UpdateBanner(),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('STICKERLAB', style: TextStyle(fontSize: 13, letterSpacing: 0.6, color: c.muted)),
                          const SizedBox(height: 4),
                          const Text('Mis paquetes', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w700, height: 1.1)),
                        ],
                      ),
                    ),
                    if (!Premium.personalBuild)
                    ListenableBuilder(
                      listenable: Premium.instance,
                      builder: (context, _) => OutlinedButton.icon(
                        onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PremiumScreen())),
                        icon: Icon(Icons.workspace_premium_rounded, color: c.violet),
                        label: Text(Premium.instance.isPremium ? 'Premium' : 'Desbloquear todo'),
                      ),
                    ),
                  ],
                ),
                ListenableBuilder(
                  listenable: Premium.instance,
                  builder: (context, _) {
                    final pm = Premium.instance;
                    if (pm.isPremium) return const SizedBox.shrink();
                    final text = switch (pm.stage) {
                      FreeStage.full => 'Versión gratis: primer paquete con todo. Te quedan ${pm.freeLeft} stickers gratis.',
                      FreeStage.basic => 'Versión gratis: te quedan ${pm.freeLeft} stickers, solo con fotos y sin quitar fondo automático.',
                      FreeStage.locked => 'Ya usaste los stickers gratis. Desbloqueá todo con un pago único para crear más.',
                    };
                    return Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(text, style: TextStyle(fontSize: 13, color: c.muted)),
                    );
                  },
                ),
                const SizedBox(height: 22),
                _CreateCard(onTap: () => startFrom(context, _pickGallery)),
                const SizedBox(height: 14),
                Row(
                  children: [
                    _SourceButton(icon: Icons.photo_library_outlined, label: 'Galería', onTap: () => startFrom(context, _pickGallery)),
                    const SizedBox(width: 10),
                    _SourceButton(icon: Icons.photo_camera_outlined, label: 'Cámara', onTap: () => startFrom(context, () => _pickCamera(context))),
                    const SizedBox(width: 10),
                    _SourceButton(icon: Icons.folder_open_outlined, label: 'Archivo', onTap: () => startFrom(context, _pickAnyFile)),
                    const SizedBox(width: 10),
                    _SourceButton(icon: Icons.emoji_emotions_outlined, label: 'Sticker', onTap: () => _editWhatsAppSticker(context)),
                    // Solo en el IPA personal: bajar un video de TikTok con su link.
                    if (Premium.personalBuild) ...[
                      const SizedBox(width: 10),
                      _SourceButton(icon: Icons.link, label: 'TikTok', onTap: () => startFrom(context, () => _pickTikTok(context))),
                    ],
                  ],
                ),
                const SizedBox(height: 26),
                Row(
                  children: [
                    const Expanded(child: Text('Paquetes', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
                    OutlinedButton.icon(
                      onPressed: () => showNewPackDialog(context),
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('Nuevo paquete'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (packs.isEmpty)
                  SectionCard(
                    child: Text(
                      'Todavía no tenés paquetes. Creá tu primer sticker y te pedimos el nombre del paquete y el autor al guardarlo.',
                      style: TextStyle(color: c.muted, height: 1.4),
                    ),
                  ),
                for (final p in packs) ...[
                  _PackCard(pack: p),
                  const SizedBox(height: 12),
                ],
                const SizedBox(height: 12),
                Text('Versión $appVersion', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: c.muted)),
              ],
            );
          },
        ),
      ),
    );
  }
}

Future<StickerPack?> showNewPackDialog(BuildContext context) async {
  if (!Premium.instance.canCreatePack &&
      !await askForPremium(context, 'La versión gratis permite ${Premium.freePacks} paquetes. Con Premium creás todos los que quieras.')) {
    return null;
  }
  if (!context.mounted) return null;
  final name = TextEditingController();
  final author = TextEditingController(text: Library.instance.defaultAuthor);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Nuevo paquete'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(controller: name, autofocus: true, maxLength: 128, decoration: const InputDecoration(labelText: 'Nombre del paquete')),
          const SizedBox(height: 8),
          TextField(controller: author, maxLength: 128, decoration: const InputDecoration(labelText: 'Autor')),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
        TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Crear')),
      ],
    ),
  );
  if (ok != true || name.text.trim().isEmpty) return null;
  try {
    return await Library.instance.createPack(name.text, author.text);
  } catch (e) {
    if (context.mounted) showMessage(context, e.toString());
    return null;
  }
}

class _CreateCard extends StatelessWidget {
  const _CreateCard({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: lime,
      borderRadius: BorderRadius.circular(24),
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
          child: Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(color: ink, borderRadius: BorderRadius.circular(16)),
                child: const Icon(Icons.add_rounded, color: lime, size: 28),
              ),
              const SizedBox(width: 16),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Crear sticker', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: ink)),
                    SizedBox(height: 2),
                    Text('Desde una foto, GIF, video o la cámara', style: TextStyle(fontSize: 14, color: Color(0xFF2F3A2A))),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SourceButton extends StatelessWidget {
  const _SourceButton({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = SLColors.of(context);
    return Expanded(
      child: Material(
        color: c.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: c.line)),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: SizedBox(
            height: 70,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, color: c.violet),
                const SizedBox(height: 6),
                Text(label, style: const TextStyle(fontSize: 13)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PackCard extends StatelessWidget {
  const _PackCard({required this.pack});
  final StickerPack pack;

  @override
  Widget build(BuildContext context) {
    final c = SLColors.of(context);
    final lib = Library.instance;
    final author = pack.publisher.isEmpty ? '' : 'por ${pack.publisher} · ';
    return Material(
      color: c.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: BorderSide(color: c.line)),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => PackScreen(packId: pack.id))),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(pack.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 2),
                        Text('$author${pack.stickers.length} de ${WaLimits.maxStickersPerPack} stickers',
                            style: TextStyle(fontSize: 13, color: c.muted)),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(color: c.chip, borderRadius: BorderRadius.circular(999)),
                    child: Text(pack.hasPendingChanges ? 'Por actualizar' : (pack.hasSound ? 'Con sonido' : 'Animado'),
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.chipText)),
                  ),
                ],
              ),
              if (pack.stickers.isNotEmpty) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    for (final s in pack.stickers.take(4)) ...[
                      StickerTile(file: lib.fileOf(pack, s.thumb), hasSound: s.audio != null, size: 64),
                      const SizedBox(width: 8),
                    ],
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
