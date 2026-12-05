import 'dart:async';

import 'package:dmv/app/di/payment_service_provider.dart';
import 'package:dmv/core/payment/store_platform.dart';
import 'package:dmv/features/payment/data/services/in_app_purchase_payment_service.dart';
import 'package:dmv/features/payment/domain/services/payment_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:mocktail/mocktail.dart';

class MockInAppPurchase extends Mock implements InAppPurchase {}

/// The composition root is the single place that binds the payment
/// provider. These tests pin the contract: every platform sells through its
/// own store — App Store on iOS, Google Play Billing on Android — and no
/// other payment rail exists.
void main() {
  late MockInAppPurchase store;
  late StreamController<List<PurchaseDetails>> purchases;

  setUp(() {
    store = MockInAppPurchase();
    purchases = StreamController<List<PurchaseDetails>>.broadcast();
    when(() => store.purchaseStream).thenAnswer((_) => purchases.stream);
  });

  tearDown(() => purchases.close());

  ProviderContainer containerFor(StorePlatform platform) => ProviderContainer(
    overrides: [
      paymentStorePlatformProvider.overrideWithValue(platform),
      inAppPurchaseStoreProvider.overrideWithValue(store),
    ],
  );

  test('iOS binds the App Store (Apple In-App Purchase)', () {
    final container = containerFor(StorePlatform.appStore);
    addTearDown(container.dispose);

    final service = container.read(paymentServiceProvider);
    expect(service, isA<InAppPurchasePaymentService>());
    expect(service.provider, PaymentProviderKind.appleInAppPurchase);
    // The purchase stream is subscribed as soon as the service exists.
    verify(() => store.purchaseStream).called(1);
  });

  test('Android binds Google Play Billing', () {
    final container = containerFor(StorePlatform.googlePlay);
    addTearDown(container.dispose);

    final service = container.read(paymentServiceProvider);
    expect(service, isA<InAppPurchasePaymentService>());
    expect(service.provider, PaymentProviderKind.googlePlayBilling);
    verify(() => store.purchaseStream).called(1);
  });
}
