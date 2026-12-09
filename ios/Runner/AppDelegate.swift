import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
  private let pasteboardType = "net.whatsapp.third-party.sticker-pack"

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)

    if let registrar = self.registrar(forPlugin: "StickerLabWhatsApp") {
      let channel = FlutterMethodChannel(name: "stickerlab/whatsapp", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { [weak self] call, result in
        guard let self = self else { return }
        switch call.method {
        case "isWhatsAppInstalled":
          result(UIApplication.shared.canOpenURL(URL(string: "whatsapp://")!))
        case "sendToWhatsApp":
          guard let args = call.arguments as? [String: Any],
                let typed = args["json"] as? FlutterStandardTypedData else {
            result(FlutterError(code: "args", message: "Falta el paquete", details: nil))
            return
          }
          self.send(typed.data, result: result)
        default:
          result(FlutterMethodNotImplemented)
        }
      }
    }

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  /// Integración oficial de WhatsApp en iOS: el paquete va en el portapapeles y
  /// luego se abre whatsapp://stickerPack.
  private func send(_ data: Data, result: @escaping FlutterResult) {
    guard let url = URL(string: "whatsapp://stickerPack"), UIApplication.shared.canOpenURL(url) else {
      result("not_installed")
      return
    }
    UIPasteboard.general.setItems(
      [[pasteboardType: data]],
      options: [
        UIPasteboard.OptionsKey.localOnly: true,
        UIPasteboard.OptionsKey.expirationDate: Date(timeIntervalSinceNow: 60),
      ]
    )
    UIApplication.shared.open(url, options: [:]) { ok in
      result(ok ? "sent" : "error:no se pudo abrir WhatsApp")
    }
  }
}
