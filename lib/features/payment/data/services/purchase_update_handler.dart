import 'dart:async';
import 'package:in_app_purchase/in_app_purchase.dart';
import '../../../../core/localization/strings_ar.dart' show stringsAr;
import '../../../../core/payment/apple_iap_diagnostics.dart';
import '../../domain/services/payment_service.dart';
import 'store_transaction_recorder.dart';

/// Routes `InAppPurchase.purchaseStream` updates either to the purchase a
/// caller is currently awaiting ([begin]) or, for everything else
/// (interrupted / pending purchases redelivered by the store, restores), to
/// unattended recording.
class PurchaseUpdateHandler {
  PurchaseUpdateHandler(this._recorder);

  final StoreTransactionRecorder _recorder;

  /// Serialises stream batches so two rapid events can't interleave their
  /// backend calls / completer settlement.
  Future<void> _queue = Future<void>.value();

  _PendingPurchase? _pending;

  /// Recording work started for transactions that no caller is awaiting.
  final Set<Future<void>> _unattendedWork = {};

  bool get hasPending => _pending != null;

  /// Registers [productId] as the purchase a caller is waiting on; the
  /// returned future completes with its terminal outcome.
  Future<PurchaseOutcome> begin(String productId) {
    final pending = _PendingPurchase(productId);
    _pending = pending;
    return pending.completer.future;
  }

  /// Drops the awaited purchase without completing it (the store sheet never
  /// opened, so the caller reports its own failure).
  void abandon() => _pending = null;

  /// Completes once every unattended recording started so far has finished.
  Future<void> drainUnattended() => Future.wait(_unattendedWork.toList());

  void enqueue(List<PurchaseDetails> purchases) {
    _queue = _queue.then((_) => _onUpdates(purchases));
  }

  void dispose() {
    final pending = _pending;
    _pending = null;
    if (pending != null && !pending.completer.isCompleted) {
      pending.completer.complete(
        PurchaseFailed(message: stringsAr['iap.error.purchase_failed']),
      );
    }
  }

  Future<void> _onUpdates(List<PurchaseDetails> purchases) async {
    for (final purchase in purchases) {
      final pending = _pending;
      if (pending != null && purchase.productID == pending.productId) {
        await _handlePending(pending, purchase);
      } else {
        await _handleUnattended(purchase);
      }
    }
  }

  Future<void> _handlePending(
    _PendingPurchase pending,
    PurchaseDetails purchase,
  ) async {
    switch (purchase.status) {
      case PurchaseStatus.pending:
        // Awaiting payment (Play "slow" methods such as cash) or approval
        // (Ask to Buy) — may take days. Release the caller with an
        // explanation; the final status arrives later on the stream and is
        // recorded as an unattended purchase.
        _settle(pending, PurchaseFailed(message: stringsAr['iap.pending']));
      case PurchaseStatus.canceled:
        await _recorder.finish(purchase);
        _settle(pending, const PurchaseCanceled());
      case PurchaseStatus.error:
        final fallback = iapUserMessage(
          'store_purchase_error',
          stringsAr['iap.error.purchase_failed']!,
          error:
              '${purchase.error?.code}: ${purchase.error?.message} '
              '(${purchase.error?.details})',
        );
        await _recorder.finish(purchase);
        _settle(
          pending,
          PurchaseFailed(message: purchase.error?.message ?? fallback),
        );
      case PurchaseStatus.purchased:
      case PurchaseStatus.restored:
        _settle(pending, await _recorder.verifyAndRecord(purchase));
    }
  }

  Future<void> _handleUnattended(PurchaseDetails purchase) async {
    switch (purchase.status) {
      case PurchaseStatus.pending:
        return;
      case PurchaseStatus.canceled:
      case PurchaseStatus.error:
        await _recorder.finish(purchase);
      case PurchaseStatus.purchased:
      case PurchaseStatus.restored:
        final work = _recorder.verifyAndRecord(purchase).then((_) {});
        _unattendedWork.add(work);
        try {
          await work;
        } finally {
          _unattendedWork.remove(work);
        }
    }
  }

  void _settle(_PendingPurchase pending, PurchaseOutcome outcome) {
    if (identical(_pending, pending)) _pending = null;
    if (!pending.completer.isCompleted) pending.completer.complete(outcome);
  }
}

class _PendingPurchase {
  _PendingPurchase(this.productId);

  final String productId;
  final Completer<PurchaseOutcome> completer = Completer<PurchaseOutcome>();
}
