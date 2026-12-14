import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'package:flutter/foundation.dart';
import 'package:in_app_purchase/in_app_purchase.dart';

import 'models.dart';

/// Versión gratis y Premium.
///
/// Gratis:
/// - Primer paquete (3 stickers): todo.
/// - Segundo paquete (3 stickers más): sin quitar fondo automático y sin
///   stickers de video (solo fotos e imágenes).
/// - Después de 6 stickers o 2 paquetes: hace falta Premium para crear más.
///   Los paquetes ya hechos se pueden seguir mandando y actualizando.
///
/// Premium: pago único (producto no consumible). El precio se define en Play
/// Console / App Store Connect con el id [productId].
enum FreeStage { full, basic, locked }

class Premium extends ChangeNotifier {
  Premium._();
  static final Premium instance = Premium._();

  /// Id del producto de pago único. Tiene que existir igual en Play Console y App Store Connect.
  static const productId = 'stickerlab_premium';
  static const freeFullStickers = 3; // primer paquete completo
  static const freeTotalStickers = 6; // segundo paquete limitado
  static const freePacks = 2;

  /// Compilación de prueba (la de GitHub): permite activar Premium sin pagar,
  /// porque los pagos de Google solo funcionan con la app bajada de la Play Store.
  static const testBuild = bool.fromEnvironment('TEST_BUILD');

  /// Compilación personal (el IPA para uso propio, fuera de la tienda): todo
  /// desbloqueado y sin ninguna opción de pago en la app.
  static const personalBuild = bool.fromEnvironment('PERSONAL_BUILD');

  final _iap = InAppPurchase.instance;
  StreamSubscription<List<PurchaseDetails>>? _sub;
  ProductDetails? product;
  bool storeAvailable = false;
  bool busy = false;
  String? lastError;

  bool get isPremium => personalBuild || Library.instance.premium || Library.instance.testPremium;

  FreeStage get stage {
    if (isPremium) return FreeStage.full;
    final made = Library.instance.stickersMade;
    if (made < freeFullStickers) return FreeStage.full;
    if (made < freeTotalStickers) return FreeStage.basic;
    return FreeStage.locked;
  }

  int get freeLeft => (freeTotalStickers - Library.instance.stickersMade).clamp(0, freeTotalStickers);

  bool get canRemoveBackground => stage == FreeStage.full;
  bool get canUseVideo => stage == FreeStage.full;
  bool get canCreateSticker => stage != FreeStage.locked;
  bool get canCreatePack => isPremium || Library.instance.packs.length < freePacks;

  Future<void> init() async {
    if (personalBuild) return; // sin tienda ni pagos
    _sub = _iap.purchaseStream.listen(_onPurchases, onError: (Object e) {
      lastError = '$e';
      notifyListeners();
    });
    try {
      storeAvailable = await _iap.isAvailable();
      if (!storeAvailable) return;
      final res = await _iap.queryProductDetails({productId});
      if (res.productDetails.isNotEmpty) product = res.productDetails.first;
      await _checkStillActive();
    } catch (e) {
      debugPrint('Tienda no disponible: $e');
    }
    notifyListeners();
  }

  /// Pide a la tienda las compras hechas antes (otro teléfono o reinstalación).
  /// Es pago único: si no aparece (por ejemplo sin internet) no se quita nada.
  Future<void> _checkStillActive() => _iap.restorePurchases();

  Future<void> _onPurchases(List<PurchaseDetails> list) async {
    for (final p in list) {
      if (p.productID != productId) continue;
      switch (p.status) {
        case PurchaseStatus.pending:
          busy = true;
        case PurchaseStatus.purchased:
        case PurchaseStatus.restored:
          busy = false;
          lastError = null;
          await Library.instance.setPremium(true);
        case PurchaseStatus.error:
          busy = false;
          lastError = p.error?.message ?? 'No se pudo completar el pago.';
        case PurchaseStatus.canceled:
          busy = false;
      }
      if (p.pendingCompletePurchase) await _iap.completePurchase(p);
    }
    notifyListeners();
  }

  /// Abre el pago único. Devuelve un mensaje si no se pudo empezar.
  Future<String?> subscribe() async {
    if (!storeAvailable) return 'La tienda no está disponible. Revisá la conexión o que la app venga de la Play Store.';
    final prod = product;
    if (prod == null) {
      return 'El pago todavía no está disponible en la tienda.'
          '${testBuild ? ' (Esta es la versión de prueba de GitHub: los pagos solo funcionan con la app bajada de la Play Store.)' : ''}';
    }
    busy = true;
    notifyListeners();
    try {
      await _iap.buyNonConsumable(purchaseParam: PurchaseParam(productDetails: prod));
      return null;
    } catch (e) {
      busy = false;
      notifyListeners();
      return 'No se pudo abrir el pago: $e';
    }
  }

  Future<void> restore() => _iap.restorePurchases();

  /// Huella SHA-256 del código de acceso para la revisión de Google Play.
  /// El código en sí no está en el repositorio: solo en la declaración de acceso.
  static const _reviewCodeHash = 'c4557cf9f3a024389e5c0d6e192294bb136011ac2bd94b572f62b806f569892a';

  /// Canjea un código de acceso. Devuelve true si desbloqueó Premium.
  Future<bool> redeemCode(String code) async {
    final norm = code.trim().toUpperCase();
    if (sha256.convert(utf8.encode(norm)).toString() != _reviewCodeHash) return false;
    await Library.instance.setTestPremium(true);
    notifyListeners();
    return true;
  }

  Future<void> setTestPremium(bool on) async {
    await Library.instance.setTestPremium(on);
    notifyListeners();
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
