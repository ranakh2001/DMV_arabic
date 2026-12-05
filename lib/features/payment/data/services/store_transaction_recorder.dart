import 'package:flutter/foundation.dart' show debugPrint;
import 'package:in_app_purchase/in_app_purchase.dart';
import '../../../../core/errors/failure.dart';
import '../../../../core/localization/strings_ar.dart' show stringsAr;
import '../../../../core/payment/apple_iap_diagnostics.dart';
import '../../../../core/payment/store_platform.dart';
import '../../../apple_iap/domain/repositories/apple_iap_repository.dart';
import '../../domain/services/payment_service.dart';

/// Consumes a Google Play purchase so the same one-time product can be
/// bought again when the subscription period ends. Returns whether Play
/// confirmed the consumption.
typedef ConsumePurchase = Future<bool> Function(PurchaseDetails purchase);

/// Verifies a store transaction with the backend, records it (this is what
/// grants entitlement), then finishes it with the store.
///
/// Finishing differs per store:
///  * **App Store** — `completePurchase()` (finishTransaction) once the
///    backend accepted the purchase, or *definitively* rejected it (4xx).
///  * **Google Play** — the products are one-time *consumables*, so an
///    accepted purchase is consumed via [ConsumePurchase] (consuming also
///    acknowledges it). If consumption fails it is at least acknowledged,
///    because Play auto-refunds purchases left unacknowledged for 3 days. A
///    purchase the backend rejected is deliberately left unacknowledged, so
///    Play refunds the user automatically.
///
/// On a network error / 5xx nothing is finished: the store redelivers the
/// transaction (StoreKit on launch, Play via `restorePurchases()`), and the
/// recording is retried — the user paid, so it must not be dropped.
class StoreTransactionRecorder {
  const StoreTransactionRecorder({
    required StorePlatform platform,
    required InAppPurchase store,
    required AppleIapRepository iapRepository,
    ConsumePurchase? consumePurchase,
  }) : _platform = platform,
       _store = store,
       _iapRepository = iapRepository,
       _consumePurchase = consumePurchase;

  final StorePlatform _platform;
  final InAppPurchase _store;
  final AppleIapRepository _iapRepository;
  final ConsumePurchase? _consumePurchase;

  bool get _isGooglePlay => _platform == StorePlatform.googlePlay;

  Future<PurchaseOutcome> verifyAndRecord(PurchaseDetails purchase) async {
    final receiptData = purchase.verificationData.serverVerificationData;
    final transactionId = _transactionIdOf(purchase);
    if (transactionId == null) {
      logIapStage('missing_transaction_id', error: purchase.productID);
      if (!_isGooglePlay) await finish(purchase);
      return PurchaseFailed(message: stringsAr['iap.error.purchase_failed']);
    }

    final verifyResult = await _iapRepository.verifyPurchase(
      platform: _platform,
      transactionId: transactionId,
      productId: purchase.productID,
      receiptData: receiptData,
    );
    if (verifyResult.isFailure) {
      return _rejected(
        purchase,
        verifyResult.failureOrNull,
        stage: 'verify_failed',
        key: 'iap.error.verify_failed',
        transactionId: transactionId,
      );
    }

    final submitResult = await _iapRepository.submitPurchase(
      platform: _platform,
      transactionId: transactionId,
      productId: purchase.productID,
      receiptData: receiptData,
    );
    if (submitResult.isFailure) {
      return _rejected(
        purchase,
        submitResult.failureOrNull,
        stage: 'record_failed',
        key: 'iap.error.purchase_failed',
        transactionId: transactionId,
      );
    }

    await _finishGranted(purchase);
    return const PurchaseSucceeded();
  }

  /// StoreKit's `transactionIdentifier`, or Play's `orderId`. Play omits the
  /// order ID for some purchases (e.g. promo codes), so the purchase token —
  /// which is unique per purchase — stands in for it there.
  String? _transactionIdOf(PurchaseDetails purchase) {
    final id = purchase.purchaseID;
    if (id != null && id.isNotEmpty) return id;
    if (!_isGooglePlay) return null;
    final token = purchase.verificationData.serverVerificationData;
    return token.isEmpty ? null : token;
  }

  Future<PurchaseOutcome> _rejected(
    PurchaseDetails purchase,
    Failure? failure, {
    required String stage,
    required String key,
    required String transactionId,
  }) async {
    final fallback = iapUserMessage(
      stage,
      stringsAr[key]!,
      error: '$transactionId: $failure',
    );
    final status = failure is ApiFailure ? failure.statusCode : null;
    final definitive = status != null && status >= 400 && status < 500;
    if (definitive && !_isGooglePlay) await finish(purchase);
    return PurchaseFailed(message: failure?.messageAr ?? fallback);
  }

  Future<void> _finishGranted(PurchaseDetails purchase) async {
    final consume = _consumePurchase;
    if (_isGooglePlay && consume != null) {
      try {
        if (await consume(purchase)) return;
        logIapStage('consume_not_ok', error: purchase.productID);
      } catch (e) {
        logIapStage('consume_exception', error: e);
      }
    }
    await finish(purchase);
  }

  /// `completePurchase()` — finishTransaction on iOS, acknowledge on
  /// Android. A no-op for transactions the store says need no completion.
  Future<void> finish(PurchaseDetails purchase) async {
    if (!purchase.pendingCompletePurchase) return;
    try {
      await _store.completePurchase(purchase);
    } catch (e, st) {
      // Nothing actionable; the store redelivers an unfinished transaction.
      debugPrint('[IAP] completePurchase threw: $e\n$st');
    }
  }
}
