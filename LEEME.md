# StickerLab: stickers animados para WhatsApp

App de Flutter para Android y iOS:

- Crea stickers animados desde fotos (PNG, JPG, HEIC, WEBP…), GIF y videos (MP4, MOV, AVI, MKV, WEBM, 3GP, FLV, WMV, MPEG…), desde la galería, cualquier archivo o la cámara (foto o video).
- Sonido: el del mismo video, un archivo importado (MP3, WAV, M4A, AAC, OGG, OPUS, FLAC, AMR, WMA, AIFF…) o una grabación con el micrófono de hasta 5 s.
- Editor con recorte de tiempo (hasta 10 s), recorte de imagen en cuadrado, rectángulo o círculo, texto y velocidad.
- Contorno (quitar fondo): detecta la silueta solo, con ML Kit en Android y Vision en iPhone con iOS 17 o más nuevo. Después se ajusta con pincel o lazo, para agregar o quitar, y el fondo queda transparente.
- Paquetes con nombre, autor e ícono. Los stickers se ordenan en grupos dentro de cada paquete y se pueden mover entre paquetes.
- El botón «Enviar a WhatsApp» manda el paquete ya convertido: WebP animado de 512×512 y menos de 500 KB, con ícono de 96×96.
- La app usa el modo claro u oscuro del teléfono.

## Lo que todavía no hace

- **El sonido no llega a WhatsApp.** La app lo guarda con cada sticker y lo reproduce, pero WhatsApp aún no tiene una forma oficial de recibir stickers con sonido desde otras apps (dijeron que está en sus planes). El punto para agregarlo cuando exista es `lib/whatsapp.dart`.
- En videos el contorno se detecta en un cuadro y queda fijo, así que funciona mejor si lo que se recorta no se mueve mucho.
- WhatsApp pide **mínimo 3 stickers por paquete**. Con menos, la app los guarda y avisa cuántos faltan.

## Requisitos

- Flutter 3.41 o más nuevo (`flutter --version`).
- Android: teléfono con Android 7.0 o más nuevo.
- iOS: una Mac con Xcode y un iPhone con iOS 15 o más nuevo.

## Cómo ponerla a funcionar (una sola vez)

Abrí una terminal **dentro de esta carpeta** y corré, en este orden:

```bash
flutter create --org com.stickerlab --project-name stickerlab --platforms android,ios .
flutter pub get
dart run tool/setup.dart
dart run flutter_launcher_icons
```

1. `flutter create` genera los archivos de Android e iOS que faltan. No reemplaza los que ya vienen aquí, como la conexión con WhatsApp, los permisos y el código de la app.
2. `flutter pub get` descarga las librerías.
3. `tool/setup.dart` sube la versión mínima a Android 7.0 e iOS 15, que es lo que pide FFmpeg.

Usá el mismo `--org` y `--project-name` de arriba: el código de Android está en `com/stickerlab/stickerlab`.

## Probar

Conectá el teléfono con la depuración USB activada y corré:

```bash
flutter run
```

En iOS, la primera vez abrí `ios/Runner.xcworkspace` en Xcode y elegí tu equipo de firma en «Signing & Capabilities».

Para revisar los paquetes en WhatsApp, el teléfono tiene que tener WhatsApp o WhatsApp Business instalado.

## Generar el instalador

- Android: `flutter build apk --release` (o `flutter build appbundle` para Google Play).
- iOS: `flutter build ipa`.

Si la vas a publicar: Apple suele rechazar apps que **solo** exportan stickers. Esta app tiene editor, grabación y organización, y eso ayuda. Antes de publicar, cambiá el `--org` por el de tu empresa y poné el nombre final.

## Versión gratis y Premium

- **Gratis:** el primer paquete (3 stickers) tiene todo. En el segundo paquete (3 stickers más) no hay quitar fondo automático ni stickers animados (video, GIF, stickers animados): solo fotos e imágenes. Después de 6 stickers o 2 paquetes hace falta Premium para crear más. Los paquetes ya hechos se pueden seguir mandando, actualizando y editando.
- **Premium:** pago único (producto no consumible) con el id `stickerlab_premium` (ver `lib/premium.dart`).
- **Para activarlo en la Play Store:** en Play Console, *Monetizar › Productos › Productos únicos* (productos integrados en la app), crear un producto con el id `stickerlab_premium` a 0.99 USD y activarlo. Hace falta una cuenta de comerciante (perfil de pagos).
- La compilación de GitHub (`TEST_BUILD=true`) trae el botón «Activar Premium de prueba», porque los pagos de Google solo funcionan con la app instalada desde la Play Store. La que se sube a la Play Store es el **AAB** (artefacto `StickerLab-playstore-aab` de cada compilación), que no tiene ese botón ni el aviso de actualización.

## Actualizaciones

- Cada vez que se sube un cambio a `main`, GitHub compila y publica en «Última versión» el APK, el IPA y `version.json`.
- La app revisa `version.json` al abrir. Si hay una versión más nueva, muestra un aviso con el botón «Descargar».
- En Android, el APK nuevo se instala **encima** del anterior y no borra los stickers. Para eso, todos los APK se firman con la misma llave, que vive en dos secretos del repositorio (Settings → Secrets and variables → Actions):
  - `ANDROID_KEYSTORE_BASE64`: la llave `stickerlab-release.jks` en base64.
  - `ANDROID_KEYSTORE_PASSWORD`: su contraseña.
- **No pierdas esa llave.** Sin ella no se pueden sacar actualizaciones que se instalen encima, y habría que desinstalar.

## Estructura

```
lib/
  main.dart              arranque y tema del sistema
  theme.dart             colores claro/oscuro
  models.dart            paquetes, stickers, grupos (library.json)
  media.dart             FFmpeg: conversión de video/audio, WebP, ícono
  whatsapp.dart          envío a WhatsApp (Android e iOS)
  widgets.dart           piezas de interfaz compartidas
  screens/
    home_screen.dart     Inicio: paquetes y crear sticker
    editor_screen.dart   Paso 1: recorte, encuadre, texto, velocidad
    sound_screen.dart    Paso 2: sonido (video, archivo, grabar)
    export_screen.dart   Paso 3: paquete, grupo, autor, emojis, enviar
    pack_screen.dart     Paquete: nombre, autor, grupos, mover, quitar
android/app/src/main/
  AndroidManifest.xml    permisos y proveedor de stickers
  kotlin/.../MainActivity.kt            abre «Agregar a WhatsApp»
  kotlin/.../StickerContentProvider.kt  WhatsApp lee los stickers de aquí
ios/Runner/
  AppDelegate.swift      envío por portapapeles a WhatsApp
  Info.plist             permisos de micrófono, cámara, fotos y whatsapp://
```

## Si algo falla

- **Error de `minSdk` en Android:** corré otra vez `dart run tool/setup.dart`.
- **Error de iOS con la versión 15.0:** en `ios/Podfile` tiene que decir `platform :ios, '15.0'`. Después corré `cd ios && pod install`.
- **El sticker pesa demasiado:** recortá un tramo más corto. La app ya baja la calidad sola hasta que el sticker quede bajo 500 KB.
- **Un paquete no aparece en WhatsApp:** revisá que tenga al menos 3 stickers.
