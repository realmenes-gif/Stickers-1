import 'package:flutter/material.dart';

import '../premium.dart';
import '../theme.dart';
import '../widgets.dart';

/// Abre la pantalla de Premium explicando [reason]. Devuelve true si al volver
/// ya es Premium.
Future<bool> askForPremium(BuildContext context, String reason) async {
  if (Premium.instance.isPremium) return true;
  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => PremiumScreen(reason: reason)));
  return Premium.instance.isPremium;
}

class PremiumScreen extends StatelessWidget {
  const PremiumScreen({super.key, this.reason});
  final String? reason;

  @override
  Widget build(BuildContext context) {
    final c = SLColors.of(context);
    final pm = Premium.instance;
    return Scaffold(
      appBar: AppBar(title: const Text('StickerLab Premium')),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: pm,
          builder: (context, _) {
            if (pm.isPremium) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.verified_rounded, size: 64, color: c.accentText),
                    const SizedBox(height: 12),
                    const Text('¡Ya sos Premium!', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 8),
                    Text('Podés usar todo sin límites.', style: TextStyle(color: c.muted)),
                    const SizedBox(height: 20),
                    FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Seguir')),
                  ]),
                ),
              );
            }
            final price = pm.product?.price;
            return ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
              children: [
                if (reason != null) ...[
                  SectionCard(child: Text(reason!, style: const TextStyle(fontWeight: FontWeight.w600, height: 1.4))),
                  const SizedBox(height: 18),
                ],
                const Text('Con Premium (pago único) tenés:', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                const SizedBox(height: 10),
                for (final (icon, text) in const [
                  (Icons.all_inclusive_rounded, 'Stickers y paquetes sin límite'),
                  (Icons.auto_fix_high_rounded, 'Quitar fondo automático y «Mejorar con lo marcado»'),
                  (Icons.movie_outlined, 'Stickers animados desde videos, GIF y stickers animados'),
                  (Icons.border_outer_rounded, 'Bordes, recortes, texto y sonido'),
                ])
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(children: [
                      Icon(icon, color: c.violet),
                      const SizedBox(width: 12),
                      Expanded(child: Text(text, style: const TextStyle(fontSize: 15))),
                    ]),
                  ),
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: pm.busy
                      ? null
                      : () async {
                          final msg = await pm.subscribe();
                          if (msg != null && context.mounted) showMessage(context, msg);
                        },
                  child: pm.busy
                      ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: ink))
                      : Text(price == null ? 'Desbloquear todo' : 'Desbloquear todo por $price'),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () async {
                    await pm.restore();
                    if (context.mounted) showMessage(context, 'Buscando compras anteriores…');
                  },
                  child: const Text('Ya pagué: restaurar compra'),
                ),
                TextButton(
                  onPressed: () => _askCode(context, pm),
                  child: const Text('Tengo un código'),
                ),
                if (pm.lastError != null) ...[
                  const SizedBox(height: 8),
                  Text(pm.lastError!, textAlign: TextAlign.center, style: const TextStyle(color: recordRed)),
                ],
                const SizedBox(height: 12),
                Text(
                  'Es un pago único: pagás una sola vez y queda desbloqueado para siempre, sin suscripción. '
                  'Si cambiás de teléfono o reinstalás la app, tocá «Ya pagué: restaurar compra» con la misma cuenta.',
                  style: TextStyle(fontSize: 12, color: c.muted, height: 1.4),
                ),
                if (Premium.testBuild) ...[
                  const SizedBox(height: 24),
                  const Divider(),
                  Text('Versión de prueba (GitHub)', style: TextStyle(fontSize: 12, color: c.muted)),
                  TextButton(
                    onPressed: () => pm.setTestPremium(true),
                    child: const Text('Activar Premium de prueba'),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

Future<void> _askCode(BuildContext context, Premium pm) async {
  final ctrl = TextEditingController();
  final code = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Código de acceso'),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        textCapitalization: TextCapitalization.characters,
        decoration: const InputDecoration(hintText: 'Escribí el código'),
        onSubmitted: (v) => Navigator.pop(ctx, v),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
        FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('Canjear')),
      ],
    ),
  );
  if (code == null || code.trim().isEmpty || !context.mounted) return;
  final ok = await pm.redeemCode(code);
  if (!context.mounted) return;
  showMessage(context, ok ? '¡Listo! Todo quedó desbloqueado.' : 'Ese código no es válido.');
}
