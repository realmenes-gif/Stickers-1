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
                const Text('Con Premium tenés:', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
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
                      : Text(price == null ? 'Suscribirme' : 'Suscribirme por $price'),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () async {
                    await pm.restore();
                    if (context.mounted) showMessage(context, 'Buscando compras anteriores…');
                  },
                  child: const Text('Ya pagué: restaurar compra'),
                ),
                if (pm.lastError != null) ...[
                  const SizedBox(height: 8),
                  Text(pm.lastError!, textAlign: TextAlign.center, style: const TextStyle(color: recordRed)),
                ],
                const SizedBox(height: 12),
                Text(
                  'La suscripción se renueva sola al mismo precio hasta que la canceles. Podés cancelarla cuando quieras desde '
                  'Google Play (Pagos y suscripciones) o, en iPhone, desde Ajustes › tu nombre › Suscripciones. '
                  'Los stickers y paquetes que ya hiciste siguen siendo tuyos aunque canceles.',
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
