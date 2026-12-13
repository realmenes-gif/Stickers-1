// Genera capturas de pantalla reales de la app (los mismos widgets) para la
// ficha de la Play Store. Se guardan en build/screenshots/.
//
//   flutter test test/screenshots_test.dart
@Tags(['screenshots'])
@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stickerlab/media.dart';
import 'package:stickerlab/models.dart';
import 'package:stickerlab/screens/editor_screen.dart';
import 'package:stickerlab/screens/home_screen.dart';
import 'package:stickerlab/screens/pack_screen.dart';
import 'package:stickerlab/screens/premium_screen.dart';
import 'package:stickerlab/theme.dart';

const _stickers = ['sol', 'gato', 'corazon', 'cafe', 'estrella', 'pizza', 'taco', 'cactus'];

Future<ByteData> _bytes(String path) async => ByteData.view((await File(path).readAsBytes()).buffer);

Future<void> _loadFonts() async {
  final roboto = FontLoader('Roboto');
  for (final w in ['Regular', 'Medium', 'Bold']) {
    roboto.addFont(_bytes('test/fonts/Roboto-$w.ttf'));
  }
  await roboto.load();
  final root = Platform.environment['FLUTTER_ROOT'];
  final icons = File('$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  if (icons.existsSync()) {
    await (FontLoader('MaterialIcons')..addFont(_bytes(icons.path))).load();
  }
}

Future<void> _setUpLibrary(Directory dir) async {
  final lib = Library.instance;
  lib.root = dir;
  lib.packs = [];
  lib.stickersMade = 4;
  lib.premium = false;
  lib.testPremium = false;

  Future<StickerPack> pack(String id, String name, String author, List<String> names, List<String> groups, {bool sent = false}) async {
    final p = StickerPack(id: id, name: name, publisher: author, groups: groups, tray: 'tray.png', imageDataVersion: 3, sentVersion: sent ? 3 : 0);
    final d = lib.packDir(p)..createSync(recursive: true);
    File('test/assets/stickers/${names.first}.png').copySync('${d.path}/tray.png');
    for (var i = 0; i < names.length; i++) {
      final n = names[i];
      File('test/assets/stickers/$n.png').copySync('${d.path}/$n.png');
      File('test/assets/stickers/$n.png').copySync('${d.path}/${n}_s.png');
      p.stickers.add(StickerItem(
        id: n,
        file: '${n}_s.png',
        thumb: '$n.png',
        audio: i.isEven ? '$n.m4a' : null,
        emojis: const ['😂'],
        group: groups[i % groups.length],
        seconds: 2.5,
      ));
    }
    return p;
  }

  lib.packs = [
    await pack('sl_demo1', 'Memes del grupo', 'Ana', _stickers, ['Risas', 'Reacciones', 'Clásicos'], sent: true),
    await pack('sl_demo2', 'Husky', 'Ana', ['sol', 'pizza', 'gato', 'corazon'], ['General']),
  ];
}

Widget _app(Widget home, {bool dark = false}) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      themeMode: dark ? ThemeMode.dark : ThemeMode.light,
      home: home,
    );

Future<void> _shoot(WidgetTester tester, Widget app, String name) async {
  final key = GlobalKey();
  await tester.pumpWidget(RepaintBoundary(key: key, child: app));
  await tester.pump();
  // Las imágenes se decodifican de verdad (fuera del reloj falso de la prueba).
  await tester.runAsync(() async {
    for (final e in find.byType(Image).evaluate()) {
      final w = e.widget as Image;
      await precacheImage(w.image, e).timeout(const Duration(seconds: 15), onTimeout: () {
        debugPrint('Imagen sin cargar en $name');
      });
    }
  });
  await tester.pump(const Duration(milliseconds: 400));
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: tester.view.devicePixelRatio).timeout(const Duration(seconds: 30));
    final png = await image.toByteData(format: ui.ImageByteFormat.png).timeout(const Duration(seconds: 30));
    final out = File('build/screenshots/$name.png')..createSync(recursive: true);
    await out.writeAsBytes(Uint8List.view(png!.buffer));
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final dir = Directory.systemTemp.createTempSync('shots');

  setUpAll(() async {
    await _loadFonts();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('stickerlab/whatsapp'),
      (call) async => call.method == 'isPackAdded' ? true : null,
    );
    await _setUpLibrary(dir);
  });

  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2340); // 20:9, como la mayoría de teléfonos
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
  }

  testWidgets('01 inicio', (tester) async {
    phone(tester);
    await _shoot(tester, _app(const HomeScreen()), '01_inicio');
  });

  testWidgets('02 paquete', (tester) async {
    phone(tester);
    await _shoot(tester, _app(const PackScreen(packId: 'sl_demo1')), '02_paquete');
  });

  testWidgets('03 editor circulo', (tester) async {
    phone(tester);
    final src = '${dir.path}/fuente.png';
    File('test/assets/stickers/sol.png').copySync(src);
    final spec = EditSpec(source: src, isImage: true, duration: 1, hasAudio: false, width: 512, height: 512)
      ..cropShape = CropShape.circle
      ..cropX = 0.12
      ..cropY = 0.06
      ..cropW = 0.76
      ..cropH = 0.76;
    await _shoot(tester, _app(EditorScreen(spec: spec)), '03_editor');
  });

  testWidgets('04 premium', (tester) async {
    phone(tester);
    await _shoot(tester, _app(const PremiumScreen()), '04_premium');
  });

  testWidgets('05 inicio oscuro', (tester) async {
    phone(tester);
    await _shoot(tester, _app(const HomeScreen(), dark: true), '05_inicio_oscuro');
  });

  testWidgets('06 paquete oscuro', (tester) async {
    phone(tester);
    await _shoot(tester, _app(const PackScreen(packId: 'sl_demo1'), dark: true), '06_paquete_oscuro');
  });
}
