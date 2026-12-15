import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';

import '../media.dart';
import '../projects.dart';
import 'editor_screen.dart';
import '../models.dart';
import '../theme.dart';
import '../whatsapp.dart';
import '../widgets.dart';
import 'export_screen.dart' show askText;

class PackScreen extends StatefulWidget {
  const PackScreen({super.key, required this.packId});
  final String packId;

  @override
  State<PackScreen> createState() => _PackScreenState();
}

class _PackScreenState extends State<PackScreen> {
  final lib = Library.instance;
  late final TextEditingController _name;
  late final TextEditingController _author;
  bool _selecting = false;
  final Set<String> _selected = {};
  String? _group; // null = todos
  bool _sending = false;
  bool _inWhatsApp = false; // el paquete ya está agregado en WhatsApp

  StickerPack? get pack => lib.byId(widget.packId);

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: pack?.name ?? '');
    _author = TextEditingController(text: pack?.publisher ?? '');
    final p = pack;
    if (p != null) {
      _inWhatsApp = p.sentToWhatsApp;
      WhatsAppStickers.isAdded(p).then((v) {
        if (mounted) setState(() => _inWhatsApp = v);
      });
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _author.dispose();
    super.dispose();
  }

  Future<void> _saveInfo() async {
    final p = pack;
    if (p == null) return;
    if (_name.text.trim().isEmpty) {
      _name.text = p.name;
      return;
    }
    if (_name.text.trim() != p.name || _author.text.trim() != p.publisher) {
      await lib.updatePackInfo(p, name: _name.text, publisher: _author.text);
    }
  }

  Future<void> _send() async {
    final p = pack;
    if (p == null) return;
    await _saveInfo();
    if (WhatsAppStickers.resendDuplicates && p.sentToWhatsApp && mounted) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Actualizar en iPhone'),
          content: const Text(WhatsAppStickers.resendTip),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Mandar')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    setState(() => _sending = true);
    final r = await WhatsAppStickers.sendPack(p);
    if (!mounted) return;
    setState(() {
      _sending = false;
      if (p.sentToWhatsApp) _inWhatsApp = true;
    });
    showMessage(context, r.message(p));
  }

  Future<void> _move() async {
    final from = pack;
    if (from == null || _selected.isEmpty) return;
    var target = from;
    var group = from.groups.isNotEmpty ? from.groups.first : 'General';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text('Mover ${_selected.length} sticker${_selected.length == 1 ? '' : 's'}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: target.id,
                decoration: const InputDecoration(labelText: 'Paquete'),
                items: [for (final p in lib.packs) DropdownMenuItem(value: p.id, child: Text(p.name))],
                onChanged: (v) => setD(() {
                  target = lib.byId(v!)!;
                  group = target.groups.isNotEmpty ? target.groups.first : 'General';
                }),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                key: ValueKey('g-${target.id}-$group'),
                initialValue: group,
                decoration: const InputDecoration(labelText: 'Grupo'),
                items: [
                  for (final g in {...target.groups, group}) DropdownMenuItem(value: g, child: Text(g)),
                  const DropdownMenuItem(value: '__nuevo__', child: Text('+ Nuevo grupo')),
                ],
                onChanged: (v) async {
                  if (v == '__nuevo__') {
                    final n = await askText(ctx, 'Nuevo grupo', 'Nombre del grupo');
                    setD(() {
                      if (n != null && n.trim().isNotEmpty) group = n.trim();
                    });
                  } else if (v != null) {
                    setD(() => group = v);
                  }
                },
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Mover')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      await lib.moveStickers(from, Set.of(_selected), target, group);
      setState(() {
        _selected.clear();
        _selecting = false;
      });
    } catch (e) {
      if (mounted) showMessage(context, e.toString());
    }
  }

  Future<void> _remove() async {
    final p = pack;
    if (p == null || _selected.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Quitar del paquete?'),
        content: Text('Se borran ${_selected.length} sticker${_selected.length == 1 ? '' : 's'} de la app.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Quitar')),
        ],
      ),
    );
    if (ok != true) return;
    await lib.removeStickers(p, Set.of(_selected));
    setState(() {
      _selected.clear();
      _selecting = false;
    });
  }

  Future<void> _deletePack() async {
    final p = pack;
    if (p == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('¿Borrar «${p.name}»?'),
        content: const Text('Se borran el paquete y todos sus stickers de la app.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Borrar')),
        ],
      ),
    );
    if (ok != true) return;
    await lib.deletePack(p);
    if (mounted) Navigator.pop(context);
  }

  void _openSticker(StickerPack p, StickerItem s) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => _StickerSheet(pack: p, sticker: s),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = SLColors.of(context);
    return ListenableBuilder(
      listenable: lib,
      builder: (context, _) {
        final p = pack;
        if (p == null) return const Scaffold(body: SizedBox());
        final shown = _group == null ? p.stickers : p.stickers.where((s) => s.group == _group).toList();
        return Scaffold(
          appBar: AppBar(
            title: const Text('Paquete'),
            actions: [
              TextButton(
                onPressed: () => setState(() {
                  _selecting = !_selecting;
                  _selected.clear();
                }),
                child: Text(_selecting ? 'Listo' : 'Seleccionar'),
              ),
              PopupMenuButton<String>(
                onSelected: (v) {
                  if (v == 'borrar') _deletePack();
                },
                itemBuilder: (_) => const [PopupMenuItem(value: 'borrar', child: Text('Borrar paquete'))],
              ),
            ],
          ),
          body: SafeArea(
            child: Column(
              children: [
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Column(children: [
                            Container(
                              width: 72,
                              height: 72,
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(color: c.tile, borderRadius: BorderRadius.circular(18)),
                              child: p.tray == null
                                  ? Icon(Icons.image_outlined, color: c.muted)
                                  : Image.file(lib.fileOf(p, p.tray!), key: ValueKey(p.imageDataVersion)),
                            ),
                            const SizedBox(height: 6),
                            Text('Ícono', style: TextStyle(fontSize: 12, color: c.muted)),
                          ]),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(children: [
                              TextField(
                                controller: _name,
                                maxLength: 128,
                                decoration: const InputDecoration(labelText: 'Nombre del paquete', counterText: ''),
                                onEditingComplete: _saveInfo,
                                onTapOutside: (_) => _saveInfo(),
                              ),
                              const SizedBox(height: 10),
                              TextField(
                                controller: _author,
                                maxLength: 128,
                                decoration: const InputDecoration(labelText: 'Autor', counterText: ''),
                                onEditingComplete: _saveInfo,
                                onTapOutside: (_) => _saveInfo(),
                              ),
                            ]),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            _groupChip(c, null, 'Todos ${p.stickers.length}'),
                            for (final g in p.groups) _groupChip(c, g, '$g ${p.stickers.where((s) => s.group == g).length}'),
                            ActionChip(
                              avatar: const Icon(Icons.add, size: 18),
                              label: const Text('Grupo'),
                              onPressed: () async {
                                final n = await askText(context, 'Nuevo grupo', 'Nombre del grupo');
                                if (n != null) await lib.addGroup(p, n);
                              },
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      if (shown.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 24),
                          child: Text('No hay stickers aquí todavía.', textAlign: TextAlign.center, style: TextStyle(color: c.muted)),
                        ),
                      GridView.count(
                        crossAxisCount: 4,
                        mainAxisSpacing: 8,
                        crossAxisSpacing: 8,
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        children: [
                          for (final s in shown) _stickerCell(c, p, s),
                        ],
                      ),
                    ],
                  ),
                ),
                if (_selecting)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                    child: SectionCard(
                      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                      child: Row(children: [
                        Expanded(
                          child: Text('${_selected.length} seleccionado${_selected.length == 1 ? '' : 's'}',
                              style: const TextStyle(fontWeight: FontWeight.w600)),
                        ),
                        TextButton(onPressed: _selected.isEmpty ? null : _move, child: const Text('Mover a…')),
                        IconButton(
                          tooltip: 'Quitar del paquete',
                          onPressed: _selected.isEmpty ? null : _remove,
                          icon: const Icon(Icons.delete_outline),
                        ),
                      ]),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: FilledButton.icon(
                    onPressed: _sending ? null : _send,
                    icon: Icon(_inWhatsApp ? Icons.sync_rounded : Icons.send_rounded),
                    label: Text(_inWhatsApp ? 'Actualizar paquete en WhatsApp' : 'Enviar paquete a WhatsApp'),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
                  child: Text(
                    !p.readyForWhatsApp
                        ? 'WhatsApp pide al menos ${WaLimits.minStickersPerPack} stickers. Te faltan ${p.missing}.'
                        : (_inWhatsApp && p.hasPendingChanges)
                            ? 'Hay cambios que todavía no están en WhatsApp. Tocá «Actualizar».'
                            : _inWhatsApp
                                ? 'Ya está en WhatsApp. Si agregás stickers, se actualiza el mismo paquete.'
                                : 'Los grupos son para ordenar en la app; en WhatsApp se ve el paquete completo.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: c.muted),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _groupChip(SLColors c, String? g, String label) {
    final on = _group == g;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: on,
        showCheckmark: false,
        onSelected: (_) => setState(() => _group = g),
      ),
    );
  }

  Widget _stickerCell(SLColors c, StickerPack p, StickerItem s) {
    final on = _selected.contains(s.id);
    return Semantics(
      button: true,
      selected: on,
      label: 'Sticker ${s.emojis.join(' ')}',
      child: GestureDetector(
        onTap: () {
          if (_selecting) {
            setState(() => on ? _selected.remove(s.id) : _selected.add(s.id));
          } else {
            _openSticker(p, s);
          }
        },
        onLongPress: () => setState(() {
          _selecting = true;
          _selected.add(s.id);
        }),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _selecting && on ? c.violet : Colors.transparent, width: 2),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              StickerTile(file: lib.fileOf(p, s.thumb), hasSound: s.audio != null),
              if (_selecting)
                Positioned(
                  right: 5,
                  top: 5,
                  child: Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(
                      color: on ? lime : Colors.transparent,
                      shape: BoxShape.circle,
                      border: on ? null : Border.all(color: c.muted, width: 2),
                    ),
                    child: on ? const Icon(Icons.check, size: 14, color: ink) : null,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Vista previa de un sticker: animación y su sonido.
class _StickerSheet extends StatefulWidget {
  const _StickerSheet({required this.pack, required this.sticker});
  final StickerPack pack;
  final StickerItem sticker;

  @override
  State<_StickerSheet> createState() => _StickerSheetState();
}

class _StickerSheetState extends State<_StickerSheet> {
  final _player = AudioPlayer();
  int _plays = 0;

  @override
  void initState() {
    super.initState();
    _player.onPlayerComplete.listen((_) {
      // Como en WhatsApp: el sonido se repite hasta 3 veces si el bucle está activo.
      if (widget.sticker.loopAudio && ++_plays < 3) _play();
    });
  }

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  bool _opening = false;

  /// Abre el editor con el proyecto guardado (o con el sticker terminado si es viejo).
  Future<void> _edit() async {
    setState(() => _opening = true);
    final lib = Library.instance;
    final p = widget.pack, st = widget.sticker;
    try {
      final spec = st.project != null
          ? await Projects.open(st.project!, lib.packDir(p))
          : await Projects.fromWebp(lib.fileOf(p, st.file).path);
      spec
        ..replacePackId = p.id
        ..replaceStickerId = st.id;
      if (!mounted) return;
      final nav = Navigator.of(context);
      nav.pop();
      nav.push(MaterialPageRoute(builder: (_) => EditorScreen(spec: spec)));
    } catch (e) {
      if (mounted) {
        setState(() => _opening = false);
        showMessage(context, e.toString());
      }
    }
  }

  Future<void> _play() async {
    final a = widget.sticker.audio;
    if (a == null) return;
    await _player.play(DeviceFileSource(Library.instance.fileOf(widget.pack, a).path));
  }

  @override
  Widget build(BuildContext context) {
    final c = SLColors.of(context);
    final s = widget.sticker;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Checkerboard(
              child: SizedBox(width: 240, height: 240, child: Image.file(Library.instance.fileOf(widget.pack, s.file))),
            ),
            const SizedBox(height: 12),
            Text('${s.emojis.join(' ')}  ·  ${s.group}  ·  ${s.seconds.toStringAsFixed(1)} s', style: TextStyle(color: c.muted)),
            if (s.audio != null) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () {
                  _plays = 0;
                  _play();
                },
                icon: const Icon(Icons.volume_up_rounded),
                label: const Text('Escuchar sonido'),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _opening ? null : _edit,
              icon: _opening
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.edit_rounded),
              label: const Text('Editar sticker'),
            ),
            if (s.project == null) ...[
              const SizedBox(height: 6),
              Text('Se edita sobre el sticker terminado (lo hiciste con una versión anterior).',
                  textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: c.muted)),
            ],
          ],
        ),
      ),
    );
  }
}
