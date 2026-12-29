import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'theme.dart';

/// Número de compilación de esta app. GitHub lo pone al compilar
/// (--dart-define=BUILD_NUMBER=...). En una compilación local vale 0 y no se
/// buscan actualizaciones.
const int appBuild = int.fromEnvironment('BUILD_NUMBER');
const String appVersion = appBuild == 0 ? 'desarrollo' : '0.1.$appBuild';

const _releaseBase = 'https://github.com/realmenes-gif/Stickers-1/releases';
const _versionUrl = '$_releaseBase/download/ultima/version.json';
const _personal = bool.fromEnvironment('PERSONAL_BUILD');
// La versión especial (todo desbloqueado, para teléfonos sin Google como Huawei)
// se actualiza con su propio APK, para no cambiarse a la de pruebas.
const _apkUrl = _personal
    ? '$_releaseBase/download/ultima/StickerLab-huawei.apk'
    : '$_releaseBase/download/ultima/StickerLab-android-arm64.apk';
const _releasePage = '$_releaseBase/tag/ultima';

class UpdateInfo {
  UpdateInfo(this.build, this.version);
  final int build;
  final String version;
}

class Updates {
  static const _channel = MethodChannel('stickerlab/tools');

  /// Devuelve la versión nueva si hay una más reciente que esta; si no, null.
  static Future<UpdateInfo?> check() async {
    // En la versión de la Play Store las actualizaciones las maneja la tienda.
    if (appBuild == 0 || !(const bool.fromEnvironment('TEST_BUILD') || _personal)) return null;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.getUrl(Uri.parse(_versionUrl));
      final res = await req.close();
      if (res.statusCode != 200) return null;
      final body = await res.transform(utf8.decoder).join();
      final j = jsonDecode(body) as Map<String, dynamic>;
      final build = (j['build'] as num?)?.toInt() ?? 0;
      if (build <= appBuild) return null;
      return UpdateInfo(build, (j['version'] as String?) ?? '0.1.$build');
    } catch (_) {
      return null; // sin internet o GitHub no responde: no molestar
    } finally {
      client.close(force: true);
    }
  }

  /// Android: descarga el APK nuevo (se instala encima, sin perder los stickers).
  /// iPhone: abre la página de descargas.
  static Future<void> open() async {
    final url = Platform.isAndroid ? _apkUrl : _releasePage;
    await _channel.invokeMethod<void>('openUrl', {'url': url});
  }
}

/// Aviso en la pantalla de inicio cuando hay una versión nueva.
class UpdateBanner extends StatefulWidget {
  const UpdateBanner({super.key});

  @override
  State<UpdateBanner> createState() => _UpdateBannerState();
}

class _UpdateBannerState extends State<UpdateBanner> {
  UpdateInfo? _info;
  bool _dismissed = false;

  @override
  void initState() {
    super.initState();
    Updates.check().then((i) {
      if (mounted && i != null) setState(() => _info = i);
    });
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    if (info == null || _dismissed) return const SizedBox.shrink();
    final c = SLColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        decoration: BoxDecoration(color: c.chip, borderRadius: BorderRadius.circular(18), border: Border.all(color: c.violet)),
        child: Row(
          children: [
            Icon(Icons.system_update_rounded, color: c.chipText),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Hay una versión nueva (${info.version})',
                      style: TextStyle(fontWeight: FontWeight.w700, color: c.chipText)),
                  const SizedBox(height: 2),
                  Text(
                    Platform.isAndroid
                        ? 'Se instala encima de esta. Tus stickers no se borran.'
                        : 'Descargala y firmala igual que la anterior.',
                    style: TextStyle(fontSize: 12, color: c.chipText),
                  ),
                ],
              ),
            ),
            TextButton(onPressed: Updates.open, child: const Text('Descargar')),
            IconButton(
              tooltip: 'Ahora no',
              onPressed: () => setState(() => _dismissed = true),
              icon: Icon(Icons.close_rounded, color: c.chipText, size: 20),
            ),
          ],
        ),
      ),
    );
  }
}
