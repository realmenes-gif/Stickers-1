// Ajustes que `flutter create` no hace solo. Ejecutar UNA vez, después de
// `flutter create`, desde la carpeta del proyecto:
//
//   dart run tool/setup.dart
//
// - Android: minSdk 24 (lo pide FFmpegKit).
// - Android: detector de contornos de ML Kit (quitar fondo).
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

  // Android: detector de contornos de ML Kit (quitar fondo).
  const mlkit = 'com.google.android.gms:play-services-mlkit-subject-segmentation:16.0.0-beta1';
  const playBase = 'com.google.android.gms:play-services-base:18.5.0'; // descarga del detector (ModuleInstall)
  // Detector de personas incluido en la app: funciona sin servicios de Google (Huawei).
  const selfie = 'com.google.mlkit:segmentation-selfie:16.0.0-beta6';
  for (final path in ['android/app/build.gradle.kts', 'android/app/build.gradle']) {
    final f = File(path);
    if (!f.existsSync()) continue;
    final s = f.readAsStringSync();
    if (s.contains('play-services-mlkit-subject-segmentation')) continue;
    final block = path.endsWith('.kts')
        ? '\ndependencies {\n    implementation("$mlkit")\n    implementation("$playBase")\n    implementation("$selfie")\n}\n'
        : "\ndependencies {\n    implementation '$mlkit'\n    implementation '$playBase'\n    implementation '$selfie'\n}\n";
    f.writeAsStringSync(s + block);
    stdout.writeln('✔ $path: ML Kit (quitar fondo)');
    changed = true;
  }

  // Android: identificador propio para la versión especial (app aparte).
  final appId = Platform.environment['STICKERLAB_APP_ID'];
  if (appId != null && appId.isNotEmpty) {
    for (final path in ['android/app/build.gradle.kts', 'android/app/build.gradle']) {
      final f = File(path);
      if (!f.existsSync()) continue;
      final s = f.readAsStringSync();
      final updated = s.replaceAll(RegExp(r'applicationId\s*=?\s*"[^"]+"'),
          path.endsWith('.kts') ? 'applicationId = "$appId"' : 'applicationId "$appId"');
      if (updated != s) {
        f.writeAsStringSync(updated);
        stdout.writeln('✔ $path: applicationId $appId');
        changed = true;
      }
    }
  }

  // Android: firma fija para poder instalar cada APK nuevo encima del anterior.
  // Usa la llave solo si existe STICKERLAB_KEYSTORE (en GitHub sale del secreto).
  final kts = File('android/app/build.gradle.kts');
  if (kts.existsSync()) {
    var s = kts.readAsStringSync();
    if (!s.contains('STICKERLAB_KEYSTORE')) {
      const signing = '''
    signingConfigs {
        create("release") {
            val ks = System.getenv("STICKERLAB_KEYSTORE")
            if (ks != null) {
                storeFile = file(ks)
                storePassword = System.getenv("STICKERLAB_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("STICKERLAB_KEY_ALIAS") ?: "stickerlab"
                keyPassword = System.getenv("STICKERLAB_KEYSTORE_PASSWORD")
            }
        }
    }

''';
      final i = s.indexOf('    buildTypes {');
      if (i >= 0) {
        s = s.replaceRange(i, i, signing);
        s = s.replaceFirst(
          'signingConfig = signingConfigs.getByName("debug")',
          'signingConfig = if (System.getenv("STICKERLAB_KEYSTORE") != null) signingConfigs.getByName("release") else signingConfigs.getByName("debug")\n'
              '            // Sin minificar el código Java/Kotlin: ML Kit y Google Play services\n'
              '            // usan reflexión y R8 los rompe (NullPointerException al quitar fondo).\n'
              '            isMinifyEnabled = false\n'
              '            isShrinkResources = false',
        );
        kts.writeAsStringSync(s);
        stdout.writeln('✔ android/app/build.gradle.kts: firma de release');
        changed = true;
      } else {
        stdout.writeln('⚠ No encontré buildTypes en build.gradle.kts: revisá la firma a mano.');
      }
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
