import 'package:in_app_purchase/in_app_purchase.dart';

/// Cheap sanity check that the platform store (App Store on iOS, Google
/// Play on Android) is reachable, run once at startup. `InAppPurchase
/// .instance` itself needs no explicit setup; `purchaseStream` is subscribed
/// by `InAppPurchasePaymentService` as soon as `paymentServiceProvider` is
/// first read.
Future<void> initializeInAppPurchase() async {
  await InAppPurchase.instance.isAvailable();
}
