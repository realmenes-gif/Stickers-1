// Ajustes que `flutter create` no hace solo. Ejecutar UNA vez, después de
// `flutter create`, desde la carpeta del proyecto:
//
//   dart run tool/setup.dart
//
// - Android: minSdk 24 (lo pide FFmpegKit).
// - iOS: versión mínima 15.0 (lo pide FFmpegKit).
import 'dart:io';

void main() {
  var changed = false;

  for (final path in ['android/app/build.gradle.kts', 'android/app/build.gradle']) {
    final f = File(path);
    if (!f.existsSync()) continue;
    final s = f.readAsStringSync();
    final out = s
        .replaceAll(RegExp(r'minSdk\s*=\s*flutter\.minSdkVersion'), 'minSdk = 24')
        .replaceAll(RegExp(r'minSdkVersion\s+flutter\.minSdkVersion'), 'minSdkVersion 24');
    if (out != s) {
      f.writeAsStringSync(out);
      stdout.writeln('✔ $path: minSdk = 24');
      changed = true;
    }
  }

  final podfile = File('ios/Podfile');
  if (podfile.existsSync()) {
    final s = podfile.readAsStringSync();
    final out = s.replaceAll(RegExp(r"#?\s*platform :ios, '[0-9.]+'"), "platform :ios, '15.0'");
    if (out != s) {
      podfile.writeAsStringSync(out);
      stdout.writeln("✔ ios/Podfile: platform :ios, '15.0'");
      changed = true;
    }
  }

  final pbx = File('ios/Runner.xcodeproj/project.pbxproj');
  if (pbx.existsSync()) {
    final s = pbx.readAsStringSync();
    final out = s.replaceAll(RegExp(r'IPHONEOS_DEPLOYMENT_TARGET = 1[0-4]\.[0-9]+;'), 'IPHONEOS_DEPLOYMENT_TARGET = 15.0;');
    if (out != s) {
      pbx.writeAsStringSync(out);
      stdout.writeln('✔ iOS: IPHONEOS_DEPLOYMENT_TARGET = 15.0');
      changed = true;
    }
  }

  stdout.writeln(changed ? 'Listo.' : 'No había nada que cambiar (¿ya se ejecutó antes?).');
}
