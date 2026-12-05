import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import '../../core/network/dio_providers.dart';
import '../../core/payment/store_platform.dart';
import '../../features/apple_iap/presentation/providers/apple_iap_data_providers.dart';
import '../../features/payment/data/services/in_app_purchase_payment_service.dart';
import '../../features/payment/data/services/store_transaction_recorder.dart';
import '../../features/payment/domain/services/payment_service.dart';
import '../../features/payment/presentation/providers/payment_data_providers.dart';
import '../../features/subscription/data/datasources/subscription_remote_data_source.dart';
import '../../features/subscription/data/repositories/subscription_repository_impl.dart';
import '../../features/subscription/domain/repositories/subscription_repository.dart';

/// Composition root for the payment provider.
///
/// Subscriptions are sold **only** through the platform store: Apple
/// In-App Purchase on iOS (App Store Guideline 3.1.1) and Google Play
/// Billing on Android (Google Play Payments policy). There is no card /
/// wallet / web checkout anywhere in the app.

/// The store for this device, exposed as a provider purely so tests can
/// exercise either branch on any host. Not overridden in production code.
final paymentStorePlatformProvider = Provider<StorePlatform>(
  (_) => Platform.isIOS ? StorePlatform.appStore : StorePlatform.googlePlay,
);

/// The `in_app_purchase` entry point; overridable with a fake store in tests.
final inAppPurchaseStoreProvider = Provider<InAppPurchase>(
  (_) => InAppPurchase.instance,
);

/// Google Play consumption of a recorded purchase, so the same one-time
/// product can be bought again later. Overridable in tests.
final consumeGooglePlayPurchaseProvider = Provider<ConsumePurchase>((ref) {
  final store = ref.watch(inAppPurchaseStoreProvider);
  return (purchase) async {
    final result = await store
        .getPlatformAddition<InAppPurchaseAndroidPlatformAddition>()
        .consumePurchase(purchase);
    return result.responseCode == BillingResponse.ok;
  };
});

/// A stateless `SubscriptionRepository` for the payment service's catalogue
/// lookup. Built here (rather than watching the one in
/// `subscription_packages_providers.dart`) to keep the import graph acyclic:
/// that file depends on [paymentServiceProvider].
final _paymentCatalogueRepositoryProvider = Provider<SubscriptionRepository>(
  (ref) => SubscriptionRepositoryImpl(
    remote: SubscriptionRemoteDataSource(ref.watch(dioProvider)),
  ),
);

final paymentServiceProvider = Provider<PaymentService>((ref) {
  final platform = ref.watch(paymentStorePlatformProvider);
  final service = InAppPurchasePaymentService(
    platform: platform,
    store: ref.watch(inAppPurchaseStoreProvider),
    iapRepository: ref.watch(appleIapRepositoryProvider),
    paymentRepository: ref.watch(paymentRepositoryProvider),
    subscriptionRepository: ref.watch(_paymentCatalogueRepositoryProvider),
    consumePurchase: platform == StorePlatform.googlePlay
        ? ref.watch(consumeGooglePlayPurchaseProvider)
        : null,
  );
  ref.onDispose(service.dispose);
  return service;
});
