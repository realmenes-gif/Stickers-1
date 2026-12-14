// Descarga de videos de TikTok a partir de un link. SOLO para la compilación
// personal (PERSONAL_BUILD, el IPA de uso propio): TikTok no tiene una forma
// oficial de descargar videos desde otras apps, así que esto no va en la
// versión de la Play Store.
//
// Se prueban dos caminos:
//  1. La página del video en tiktok.com: trae un JSON con la dirección del
//     archivo; se descarga con las mismas cookies que dio la página.
//  2. Si eso falla (TikTok cambia la página seguido), el servicio público
//     tikwm.com, que devuelve la dirección del video sin marca de agua.
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

class TikTok {
  static const _ua =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1';

  /// Saca el primer link de TikTok de un texto (lo que se copia con
  /// «Compartir › Copiar enlace» trae a veces texto alrededor).
  static String? findLink(String text) {
    final m = RegExp(r'https?://[\w.-]*tiktok\.com/[^\s]+', caseSensitive: false).firstMatch(text);
    return m?.group(0);
  }

  /// Descarga el video y devuelve la ruta del .mp4.
  static Future<String> download(String link) async {
    final client = HttpClient()
      ..userAgent = _ua
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final errors = <String>[];
      for (final way in [_fromPage, _fromTikwm]) {
        try {
          final path = await way(client, link);
          if (path != null) return path;
        } catch (e) {
          errors.add(e.toString());
        }
      }
      throw Exception('No se pudo bajar el video de TikTok. Revisá que el link sea de un video público '
          '(o guardalo desde TikTok con Compartir › Guardar video y elegilo en Galería).');
    } finally {
      client.close(force: true);
    }
  }

  // ---------- 1. Página del video
  static Future<String?> _fromPage(HttpClient client, String link) async {
    final cookies = <Cookie>[];
    // Sigue las redirecciones a mano para guardar las cookies de cada paso
    // (los links cortos vm.tiktok.com / vt.tiktok.com redirigen).
    var uri = Uri.parse(link);
    String html = '';
    for (var i = 0; i < 6; i++) {
      final req = await client.getUrl(uri);
      req.followRedirects = false;
      req.headers.set(HttpHeaders.acceptHeader, 'text/html,application/xhtml+xml');
      req.headers.set(HttpHeaders.acceptLanguageHeader, 'es-419,es;q=0.9,en;q=0.8');
      req.cookies.addAll(cookies);
      final res = await req.close();
      _keep(cookies, res.cookies);
      if (res.isRedirect) {
        final loc = res.headers.value(HttpHeaders.locationHeader);
        await res.drain<void>();
        if (loc == null) return null;
        uri = uri.resolve(loc);
        continue;
      }
      html = await res.transform(utf8.decoder).join();
      break;
    }
    final m = RegExp(r'<script[^>]+id="__UNIVERSAL_DATA_FOR_REHYDRATION__"[^>]*>(.*?)</script>', dotAll: true).firstMatch(html);
    if (m == null) return null;
    final data = jsonDecode(m.group(1)!) as Map<String, dynamic>;
    final item = (((data['__DEFAULT_SCOPE__'] as Map?)?['webapp.video-detail'] as Map?)?['itemInfo'] as Map?)?['itemStruct'] as Map?;
    final video = item?['video'] as Map?;
    if (video == null) return null;
    final candidates = <String>[];
    for (final b in (video['bitrateInfo'] as List?) ?? const []) {
      final urls = ((b as Map)['PlayAddr'] as Map?)?['UrlList'] as List?;
      if (urls != null) candidates.addAll(urls.whereType<String>());
    }
    for (final k in ['playAddr', 'downloadAddr']) {
      final v = video[k];
      if (v is String && v.isNotEmpty) candidates.add(v);
    }
    for (final url in candidates) {
      final path = await _save(client, Uri.parse(url), cookies: cookies, referer: 'https://www.tiktok.com/');
      if (path != null) return path;
    }
    return null;
  }

  // ---------- 2. tikwm.com
  static Future<String?> _fromTikwm(HttpClient client, String link) async {
    final api = Uri.https('www.tikwm.com', '/api/', {'url': link, 'hd': '1'});
    final req = await client.getUrl(api);
    final res = await req.close();
    if (res.statusCode != 200) {
      await res.drain<void>();
      return null;
    }
    final body = jsonDecode(await res.transform(utf8.decoder).join()) as Map<String, dynamic>;
    final data = body['data'] as Map?;
    if (data == null) return null;
    for (final k in ['hdplay', 'play', 'wmplay']) {
      final v = data[k];
      if (v is! String || v.isEmpty) continue;
      final uri = v.startsWith('http') ? Uri.parse(v) : Uri.parse('https://www.tikwm.com').resolve(v);
      final path = await _save(client, uri);
      if (path != null) return path;
    }
    return null;
  }

  // ---------- Descarga a un archivo temporal
  static Future<String?> _save(HttpClient client, Uri uri, {List<Cookie> cookies = const [], String? referer}) async {
    final req = await client.getUrl(uri);
    req.cookies.addAll(cookies);
    if (referer != null) req.headers.set(HttpHeaders.refererHeader, referer);
    final res = await req.close();
    final type = res.headers.contentType?.mimeType ?? '';
    if (res.statusCode != 200 || !(type.startsWith('video/') || type == 'application/octet-stream' || type.isEmpty)) {
      await res.drain<void>();
      return null;
    }
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/tiktok_${DateTime.now().millisecondsSinceEpoch}.mp4');
    final sink = file.openWrite();
    await res.pipe(sink);
    // Un video de verdad pesa más de unos pocos KB y empieza con un bloque "ftyp".
    final bytes = await file.length();
    final head = await file.openRead(0, 12).expand((b) => b).toList();
    if (bytes < 20 * 1024 || head.length < 12 || String.fromCharCodes(head.sublist(4, 8)) != 'ftyp') {
      await file.delete();
      return null;
    }
    return file.path;
  }

  static void _keep(List<Cookie> jar, List<Cookie> fresh) {
    for (final c in fresh) {
      jar.removeWhere((o) => o.name == c.name);
      jar.add(Cookie(c.name, c.value));
    }
  }
}
