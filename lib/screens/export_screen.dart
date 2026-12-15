import 'dart:io';

import 'package:flutter/material.dart';

import '../media.dart';
import '../models.dart';
import '../premium.dart';
import 'premium_screen.dart';
import '../theme.dart';
import '../whatsapp.dart';
import '../widgets.dart';
import 'home_screen.dart';
import 'pack_screen.dart';

const _emojiChoices = ['😂', '❤️', '😍', '👍', '😮', '😢', '😡', '🎉', '🙏', '🔥', '😎', '🤣'];
const _newPack = '__nuevo_paquete__';
const _newGroup = '__nuevo_grupo__';

class ExportScreen extends StatefulWidget {
  const ExportScreen({super.key, required this.spec});
  final EditSpec spec;

  @override
  State<ExportScreen> createState() => _ExportScreenState();
}

class _ExportScreenState extends State<ExportScreen> {
  RenderResult? _result;
  String? _error;
  String _step = 'Preparando…';
  bool _sending = false;

  String? _packId;
  String _group = 'General';
  final _author = TextEditingController();
  final Set<String> _emojis = {'😂'};

  final lib = Library.instance;

  @override
  void initState() {
    super.initState();
    final editingPack = widget.spec.replacePackId == null ? null : lib.byId(widget.spec.replacePackId!);
    if (editingPack != null) {
      // Editando un sticker guardado: mismo paquete, grupo y emojis.
      _selectPack(editingPack);
      final old = editingPack.stickers.where((x) => x.id == widget.spec.replaceStickerId).firstOrNull;
      if (old != null) {
        _group = old.group.isEmpty ? _group : old.group;
        _emojis
          ..clear()
          ..addAll(old.emojis);
      }
    } else if (lib.packs.isNotEmpty) {
      _selectPack(lib.packs.last);
    }
    _render();
  }

  @override
  void dispose() {
    _author.dispose();
    super.dispose();
  }

  void _selectPack(StickerPack p) {
    _packId = p.id;
    _author.text = p.publisher.isEmpty ? lib.defaultAuthor : p.publisher;
    _group = p.groups.isNotEmpty ? p.groups.first : 'General';
  }

  Future<void> _render() async {
    setState(() {
      _error = null;
      _result = null;
    });
    try {
      final r = await Media.renderSticker(widget.spec, onStep: (t) {
        if (mounted) setState(() => _step = t);
      });
      if (mounted) setState(() => _result = r);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  Future<void> _onPackChanged(String? v) async {
    if (v == _newPack) {
      final p = await showNewPackDialog(context);
      setState(() {
        if (p != null) _selectPack(p);
      });
      return;
    }
    final p = v == null ? null : lib.byId(v);
    if (p != null) setState(() => _selectPack(p));
  }

  Future<void> _onGroupChanged(String? v) async {
    if (v == _newGroup) {
      final name = await _askText(context, 'Nuevo grupo', 'Nombre del grupo');
      setState(() {
        if (name != null && name.trim().isNotEmpty) _group = name.trim();
      });
      return;
    }
    if (v != null) setState(() => _group = v);
  }

  /// Guarda el sticker en el paquete. Si [send] es true, además lo manda a WhatsApp.
  Future<void> _save({required bool send}) async {
    final editing = widget.spec.replaceStickerId != null;
    if (!editing && !Premium.instance.canCreateSticker &&
        !await askForPremium(context, 'Ya usaste los ${Premium.freeTotalStickers} stickers de la versión gratis. Con Premium guardás todos los que quieras.')) {
      return;
    }
    if (!mounted) return;
    final r = _result;
    var pack = _packId == null ? null : lib.byId(_packId!);
    if (r == null) return;
    if (pack == null) {
      pack = await showNewPackDialog(context);
      if (pack == null) return;
      setState(() => _selectPack(pack!));
    }
    setState(() => _sending = true);
    try {
      if (_author.text.trim() != pack.publisher) await lib.updatePackInfo(pack, publisher: _author.text);
      // Si se edita un sticker y se deja en su mismo paquete, se reemplaza; si se
      // elige otro paquete, se agrega como sticker nuevo allá.
      final replaceId = pack.id == widget.spec.replacePackId ? widget.spec.replaceStickerId : null;
      await lib.addSticker(pack, r,
          emojis: _emojis.toList(), group: _group, loopAudio: widget.spec.loopAudio, spec: widget.spec, replaceId: replaceId);

      String msg;
      if (!send) {
        msg = pack.sentToWhatsApp
            ? 'Guardado en «${pack.name}». Cuando quieras, tocá «Actualizar paquete en WhatsApp».'
            : 'Guardado en «${pack.name}». Cuando quieras, mandalo desde el paquete.';
        if (pack.missing > 0) msg += ' (WhatsApp pide al menos ${WaLimits.minStickersPerPack}: te faltan ${pack.missing}).';
      } else if (pack.readyForWhatsApp) {
        final wasSent = pack.sentToWhatsApp;
        final res = await WhatsAppStickers.sendPack(pack);
        msg = res.message(pack);
        if (wasSent && WhatsAppStickers.resendDuplicates) msg += ' ${WhatsAppStickers.resendTip}';
      } else {
        msg = 'Guardado en «${pack.name}». WhatsApp pide al menos ${WaLimits.minStickersPerPack} stickers por paquete: '
            'te faltan ${pack.missing} para mandarlo.';
      }
      if (!mounted) return;
      final nav = Navigator.of(context);
      final messenger = ScaffoldMessenger.of(context);
      nav.popUntil((route) => route.isFirst);
      nav.push(MaterialPageRoute(builder: (_) => PackScreen(packId: pack!.id)));
      messenger.showSnackBar(SnackBar(content: Text(msg), duration: const Duration(seconds: 6)));
    } catch (e) {
      if (mounted) showMessage(context, e.toString());
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = SLColors.of(context);
    final r = _result;
    final pack = _packId == null ? null : lib.byId(_packId!);
    final groups = {...?pack?.groups, _group}.toList();

    return Scaffold(
      appBar: AppBar(title: const StepTitle('Guardar y enviar', 'Paso 3 de 3')),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                children: [
                  SectionCard(
                    child: _error != null
                        ? Column(children: [
                            Text(_error!, style: const TextStyle(height: 1.4)),
                            const SizedBox(height: 12),
                            OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Volver a editar')),
                          ])
                        : r == null
                            ? Row(children: [
                                const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 3)),
                                const SizedBox(width: 16),
                                Expanded(child: Text(_step)),
                              ])
                            : Row(
                                children: [
                                  Stack(children: [
                                    Checkerboard(
                                      radius: 20,
                                      child: SizedBox(width: 104, height: 104, child: Image.file(File(r.webp), fit: BoxFit.contain)),
                                    ),
                                    if (r.audio != null) const Positioned(right: 6, bottom: 6, child: SoundBadge(size: 26)),
                                  ]),
                                  const SizedBox(width: 16),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const Text('Sticker listo', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                                        const SizedBox(height: 6),
                                        _check(c, 'WebP animado · ${(r.bytes / 1024).round()} KB'),
                                        _check(c, 'Animación de ${r.seconds.toStringAsFixed(1)} s'),
                                        if (r.audio != null) _check(c, 'Sonido de ${r.audioSeconds.toStringAsFixed(1)} s guardado'),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                  ),
                  const SizedBox(height: 18),
                  DropdownButtonFormField<String>(
                    key: ValueKey('pack-$_packId-${lib.packs.length}'),
                    initialValue: _packId,
                    decoration: const InputDecoration(labelText: 'Paquete'),
                    hint: const Text('Elegí o creá un paquete'),
                    items: [
                      for (final p in lib.packs)
                        DropdownMenuItem(value: p.id, child: Text('${p.name} (${p.stickers.length} de ${WaLimits.maxStickersPerPack})')),
                      const DropdownMenuItem(value: _newPack, child: Text('+ Nuevo paquete')),
                    ],
                    onChanged: _onPackChanged,
                  ),
                  const SizedBox(height: 14),
                  DropdownButtonFormField<String>(
                    key: ValueKey('group-$_packId-$_group'),
                    initialValue: _group,
                    decoration: const InputDecoration(labelText: 'Grupo dentro del paquete'),
                    items: [
                      for (final g in groups) DropdownMenuItem(value: g, child: Text(g)),
                      const DropdownMenuItem(value: _newGroup, child: Text('+ Nuevo grupo')),
                    ],
                    onChanged: _onGroupChanged,
                  ),
                  const SizedBox(height: 14),
                  TextField(controller: _author, maxLength: 128, decoration: const InputDecoration(labelText: 'Autor')),
                  const SizedBox(height: 6),
                  const Text('Emojis para encontrarlo en WhatsApp (hasta 3)', style: TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final e in _emojiChoices)
                        FilterChip(
                          label: Text(e, style: const TextStyle(fontSize: 20)),
                          selected: _emojis.contains(e),
                          showCheckmark: false,
                          onSelected: (on) => setState(() {
                            if (on && _emojis.length < 3) _emojis.add(e);
                            if (!on && _emojis.length > 1) _emojis.remove(e);
                          }),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(56),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                      ),
                      onPressed: (r == null || _sending) ? null : () => _save(send: false),
                      icon: const Icon(Icons.save_alt_rounded),
                      label: Text(widget.spec.replaceStickerId != null ? 'Guardar cambios' : 'Guardar'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: (r == null || _sending) ? null : () => _save(send: true),
                      icon: _sending
                          ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: ink))
                          : const Icon(Icons.send_rounded),
                      label: const Text('Guardar y enviar'),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
              child: Text('«Guardar» lo deja en el paquete; después lo mandás o actualizás desde Paquetes.',
                  textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: c.muted)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _check(SLColors c, String text) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(children: [
          Icon(Icons.check_rounded, size: 16, color: c.accentText),
          const SizedBox(width: 6),
          Expanded(child: Text(text, style: TextStyle(fontSize: 13, color: c.soft))),
        ]),
      );
}

Future<String?> _askText(BuildContext context, String title, String label) async {
  final ctrl = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(controller: ctrl, autofocus: true, maxLength: 40, decoration: InputDecoration(labelText: label)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
        TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Listo')),
      ],
    ),
  );
  return ok == true ? ctrl.text : null;
}

Future<String?> askText(BuildContext context, String title, String label) => _askText(context, title, label);
