import 'dart:async';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show PlatformException;
import 'package:in_app_purchase/in_app_purchase.dart';
import '../../../../core/localization/strings_ar.dart' show stringsAr;
import '../../../../core/payment/apple_iap_diagnostics.dart';
import '../../../../core/payment/store_platform.dart';
import '../../../../core/payment/store_product_catalog.dart';
import '../../../../core/utils/result.dart';
import '../../../apple_iap/domain/repositories/apple_iap_repository.dart';
import '../../../subscription/domain/entities/subscription_package.dart';
import '../../../subscription/domain/entities/subscription_plan.dart';
import '../../../subscription/domain/repositories/subscription_repository.dart';
import '../../domain/repositories/payment_repository.dart';
import '../../domain/services/payment_service.dart';
import 'purchase_update_handler.dart';
import 'store_catalogue.dart';
import 'store_transaction_recorder.dart';

/// [PaymentService] backed by the platform store through the
/// `in_app_purchase` package — Apple In-App Purchase on iOS, Google Play
/// Billing on Android ([StorePlatform]). Sells `com.dmv.us.monthly` /
/// `com.dmv.us.sixmonths` (see [StoreProductCatalog]).
///
/// Lifecycle of one purchase:
///  1. `isAvailable()` → `queryProductDetails({productId})`.
///  2. Best-effort: fetch an opaque account token from the backend and, if
///     it's a well-formed UUID, attach it as `applicationUserName`
///     (StoreKit `appAccountToken` / Play `obfuscatedAccountId`). A failure
///     here does **not** block the purchase.
///  3. `buyNonConsumable(...)` — the answer arrives asynchronously on
///     [InAppPurchase.purchaseStream]; a [Completer] bridges it back into the
///     `Future<PurchaseOutcome>` returned by [purchaseSubscription]. (On
///     Google Play this is the same as `buyConsumable(autoConsume: false)`:
///     the purchase is consumed only after the backend recorded it.)
///  4. [PurchaseUpdateHandler] routes the stream update; on
///     `purchased`/`restored` [StoreTransactionRecorder] verifies and
///     records it with the backend, then finishes it with the store.
///
/// The stream is subscribed for the whole lifetime of the service so
/// transactions interrupted in a previous session are still recorded.
class InAppPurchasePaymentService implements PaymentService {
  InAppPurchasePaymentService({
    required StorePlatform platform,
    required InAppPurchase store,
    required AppleIapRepository iapRepository,
    required PaymentRepository paymentRepository,
    required SubscriptionRepository subscriptionRepository,
    ConsumePurchase? consumePurchase,
    Duration restoreGracePeriod = const Duration(seconds: 2),
  }) : _platform = platform,
       _store = store,
       _iapRepository = iapRepository,
       _paymentRepository = paymentRepository,
       _catalogue = StoreCatalogue(
         store: store,
         subscriptionRepository: subscriptionRepository,
       ),
       _updates = PurchaseUpdateHandler(
         StoreTransactionRecorder(
           platform: platform,
           store: store,
           iapRepository: iapRepository,
           consumePurchase: consumePurchase,
         ),
       ),
       _restoreGracePeriod = restoreGracePeriod {
    _streamSubscription = _store.purchaseStream.listen(
      _updates.enqueue,
      onError: (Object error) {
        // Stream errors are not tied to a specific purchase; the in-flight
        // one (if any) will surface its own error/cancel event.
        debugPrint('[IAP] purchaseStream error: $error');
      },
    );
  }

  final StorePlatform _platform;
  final InAppPurchase _store;
  final AppleIapRepository _iapRepository;
  final PaymentRepository _paymentRepository;
  final StoreCatalogue _catalogue;
  final PurchaseUpdateHandler _updates;
  final Duration _restoreGracePeriod;

  StreamSubscription<List<PurchaseDetails>>? _streamSubscription;

  @override
  PaymentProviderKind get provider => switch (_platform) {
    StorePlatform.appStore => PaymentProviderKind.appleInAppPurchase,
    StorePlatform.googlePlay => PaymentProviderKind.googlePlayBilling,
  };

  @override
  Future<Result<List<SubscriptionPackage>>> getAvailablePlans() =>
      _catalogue.availablePlans();

  @override
  Future<PurchaseOutcome> purchaseSubscription(SubscriptionPlan plan) async {
    if (_updates.hasPending) {
      return PurchaseFailed(
        message: stringsAr['iap.error.purchase_in_progress'],
      );
    }
    if (!await _store.isAvailable()) {
      return _failed('store_unavailable', 'iap.error.unavailable');
    }

    final productId = StoreProductCatalog.productIdForDurationDays(
      plan.durationDays,
    );
    if (productId == null) {
      return _failed(
        'plan_duration_unmapped',
        'iap.error.product_not_found',
        error: '${plan.id}: ${plan.durationDays} days',
      );
    }
    final ProductDetailsResponse response;
    try {
      response = await _store.queryProductDetails({productId});
    } catch (e) {
      return _failed(
        'query_product_details_exception',
        'iap.error.product_not_found',
        error: e,
      );
    }
    if (response.error != null || response.productDetails.isEmpty) {
      return _failed(
        'product_not_found',
        'iap.error.product_not_found',
        error:
            'notFoundIDs=${response.notFoundIDs} '
            'error=${response.error?.code}: ${response.error?.message}',
      );
    }

    final applicationUserName = await _applicationUserName();
    final outcome = _updates.begin(productId);
    final launchFailure = await _launch(
      response.productDetails.first,
      applicationUserName,
    );
    if (launchFailure != null) {
      _updates.abandon();
      return launchFailure;
    }
    return outcome;
  }

  /// Opens the store's payment sheet. Null when it opened; otherwise the
  /// failure to report.
  Future<PurchaseFailed?> _launch(
    ProductDetails product,
    String? applicationUserName,
  ) async {
    try {
      final launched = await _store.buyNonConsumable(
        purchaseParam: PurchaseParam(
          productDetails: product,
          applicationUserName: applicationUserName,
        ),
      );
      if (launched) return null;
      return _failed('buy_launch_returned_false', 'iap.error.purchase_failed');
    } on PlatformException catch (e) {
      final fallback = _failed(
        'buy_launch_platform_exception',
        'iap.error.purchase_failed',
        error: '${e.code}: ${e.message}',
      );
      return e.message == null ? fallback : PurchaseFailed(message: e.message);
    } catch (e) {
      return _failed(
        'buy_launch_exception',
        'iap.error.purchase_failed',
        error: e,
      );
    }
  }

  /// The backend's per-user account token, only if it is the UUID the
  /// backend hands out (`Str::uuid()`). It merely lets the backend pre-link
  /// the transaction (`/subscriptions/verify` already authenticates the
  /// caller), so any failure just means "no token".
  Future<String?> _applicationUserName() async {
    final tokenResult = await _iapRepository.getAccountToken();
    if (tokenResult.isFailure) {
      logIapStage('account_token_failed', error: tokenResult.failureOrNull);
      return null;
    }
    final token = tokenResult.valueOrNull;
    if (token != null && _uuidPattern.hasMatch(token)) return token;
    if (token != null) {
      logIapStage('account_token_invalid_format', error: token);
    }
    return null;
  }

  static final RegExp _uuidPattern = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  PurchaseFailed _failed(String stage, String key, {Object? error}) =>
      PurchaseFailed(
        message: iapUserMessage(stage, stringsAr[key]!, error: error),
      );

  /// Triggers the store's restore (StoreKit replays non-consumables; Play
  /// re-delivers purchases that are owned but not yet consumed — i.e. any
  /// purchase whose recording was interrupted). Each one is verified and
  /// recorded by the stream handler. The subscriptions themselves are tied
  /// to the account on the backend, which therefore stays the source of
  /// truth: after a short grace period the backend is asked whether the
  /// account is active.
  @override
  Future<PurchaseOutcome> restorePurchases() async {
    if (!await _store.isAvailable()) {
      return _failed('restore_store_unavailable', 'iap.error.unavailable');
    }
    await resumeInterruptedPurchases();
    await Future<void>.delayed(_restoreGracePeriod);
    await _updates.drainUnattended();

    final status = await _paymentRepository.getSubscriptionStatus();
    return status.fold(
      onSuccess: (s) => s.hasActiveSubscription
          ? const PurchaseSucceeded()
          : PurchaseFailed(message: stringsAr['payment.restore.none']),
      onFailure: (failure) => PurchaseFailed(message: failure.messageAr),
    );
  }

  /// Google Play does not push these on launch the way StoreKit does, so
  /// `main()` calls this once at startup on Android.
  @override
  Future<void> resumeInterruptedPurchases() async {
    try {
      await _store.restorePurchases();
    } catch (e, st) {
      debugPrint('[IAP] restorePurchases threw: $e\n$st');
    }
  }

  @override
  void dispose() {
    _streamSubscription?.cancel();
    _streamSubscription = null;
    _updates.dispose();
  }
}
