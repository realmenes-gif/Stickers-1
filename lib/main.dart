import 'package:flutter/material.dart';

import 'models.dart';
import 'premium.dart';
import 'screens/home_screen.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Library.instance.load();
  Premium.instance.init(); // sin esperar: revisa la suscripción en segundo plano
  runApp(const StickerLabApp());
}

class StickerLabApp extends StatelessWidget {
  const StickerLabApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'StickerLab',
      debugShowCheckedModeBanner: false,
      // Sigue el modo claro u oscuro del teléfono.
      themeMode: ThemeMode.system,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      home: const HomeScreen(),
    );
  }
}
