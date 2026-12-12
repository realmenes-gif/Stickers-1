import 'dart:async';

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
/// Premium: suscripción (el precio y la frecuencia se definen en Play Console /
/// App Store Connect con el id [productId]).
enum FreeStage { full, basic, locked }

class Premium extends ChangeNotifier {
  Premium._();
  static final Premium instance = Premium._();

  /// Id de la suscripción. Tiene que existir igual en Play Console y App Store Connect.
  static const productId = 'stickerlab_premium';
  static const freeFullStickers = 3; // primer paquete completo
  static const freeTotalStickers = 6; // segundo paquete limitado
  static const freePacks = 2;

  /// Compilación de prueba (la de GitHub): permite activar Premium sin pagar,
  /// porque los pagos de Google solo funcionan con la app bajada de la Play Store.
  static const testBuild = bool.fromEnvironment('TEST_BUILD');

  final _iap = InAppPurchase.instance;
  StreamSubscription<List<PurchaseDetails>>? _sub;
  ProductDetails? product;
  bool storeAvailable = false;
  bool busy = false;
  String? lastError;

  bool get isPremium => Library.instance.premium || Library.instance.testPremium;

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

  /// Revisa con la tienda si la suscripción sigue activa (por si se canceló).
  Future<void> _checkStillActive() async {
    var restored = false;
    late StreamSubscription<List<PurchaseDetails>> sub;
    sub = _iap.purchaseStream.listen((list) {
      if (list.any((p) => p.productID == productId && (p.status == PurchaseStatus.restored || p.status == PurchaseStatus.purchased))) {
        restored = true;
      }
    });
    await _iap.restorePurchases();
    await Future<void>.delayed(const Duration(seconds: 10));
    await sub.cancel();
    if (!restored && Library.instance.premium) {
      await Library.instance.setPremium(false);
      notifyListeners();
    }
  }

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

  /// Abre el pago de la suscripción. Devuelve un mensaje si no se pudo empezar.
  Future<String?> subscribe() async {
    if (!storeAvailable) return 'La tienda no está disponible. Revisá la conexión o que la app venga de la Play Store.';
    final prod = product;
    if (prod == null) {
      return 'La suscripción todavía no está disponible en la tienda.'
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
