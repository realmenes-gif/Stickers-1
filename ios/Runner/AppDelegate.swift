import CoreImage
import Flutter
import UIKit
import Vision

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

    if let registrar = self.registrar(forPlugin: "StickerLabTools") {
      let tools = FlutterMethodChannel(name: "stickerlab/tools", binaryMessenger: registrar.messenger())
      tools.setMethodCallHandler { [weak self] call, result in
        if call.method == "openUrl",
           let args = call.arguments as? [String: Any],
           let s = args["url"] as? String, let url = URL(string: s) {
          UIApplication.shared.open(url, options: [:]) { _ in result(nil) }
          return
        }
        guard call.method == "removeBackground",
              let args = call.arguments as? [String: Any],
              let path = args["path"] as? String,
              let out = args["out"] as? String else {
          result(FlutterMethodNotImplemented)
          return
        }
        self?.removeBackground(path: path, out: out, result: result)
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

  /// Quita el fondo con Vision (iOS 17+), todo en el teléfono. Guarda un PNG
  /// transparente del mismo tamaño que la imagen.
  private func removeBackground(path: String, out: String, result: @escaping FlutterResult) {
    guard #available(iOS 17.0, *) else {
      result(FlutterError(code: "unsupported", message: nil, details: nil))
      return
    }
    DispatchQueue.global(qos: .userInitiated).async {
      func finish(_ value: Any?) { DispatchQueue.main.async { result(value) } }
      guard let input = CIImage(contentsOf: URL(fileURLWithPath: path)) else {
        finish(FlutterError(code: "read", message: "No se pudo abrir la imagen", details: nil))
        return
      }
      let handler = VNImageRequestHandler(ciImage: input)
      let request = VNGenerateForegroundInstanceMaskRequest()
      do {
        try handler.perform([request])
        guard let observation = request.results?.first, !observation.allInstances.isEmpty else {
          finish(FlutterError(code: "empty", message: nil, details: nil))
          return
        }
        let buffer = try observation.generateMaskedImage(
          ofInstances: observation.allInstances, from: handler, croppedToInstancesExtent: false)
        let image = CIImage(cvPixelBuffer: buffer)
        let context = CIContext()
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
          finish(FlutterError(code: "write", message: nil, details: nil))
          return
        }
        try context.writePNGRepresentation(of: image, to: URL(fileURLWithPath: out), format: .RGBA8, colorSpace: colorSpace)
        finish(out)
      } catch {
        finish(FlutterError(code: "failed", message: error.localizedDescription, details: nil))
      }
    }
  }
}
