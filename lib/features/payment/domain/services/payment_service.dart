import '../../../../core/utils/result.dart';
import '../../../subscription/domain/entities/subscription_package.dart';
import '../../../subscription/domain/entities/subscription_plan.dart';

/// Which store a [PaymentService] implementation talks to.
enum PaymentProviderKind { appleInAppPurchase, googlePlayBilling }

/// Terminal result of one purchase (or restore) attempt.
sealed class PurchaseOutcome {
  const PurchaseOutcome();
}

/// The store confirmed the transaction and the backend recorded it.
/// Backend entitlement may still be catching up — callers poll
/// `/subscriptions/status` afterwards.
final class PurchaseSucceeded extends PurchaseOutcome {
  const PurchaseSucceeded();
}

/// The user dismissed the store's payment sheet. Nothing was charged.
final class PurchaseCanceled extends PurchaseOutcome {
  const PurchaseCanceled();
}

/// The purchase did not go through (or is still awaiting payment / approval).
/// [message] is user-facing (Arabic-first, matching the rest of the app) and
/// may be null when the store gave no usable text — the screen then falls
/// back to a generic error string.
final class PurchaseFailed extends PurchaseOutcome {
  const PurchaseFailed({this.message});

  final String? message;
}

/// Platform store purchase provider behind the subscription checkout.
///
/// Bound once at the composition root
/// (`lib/app/di/payment_service_provider.dart`) to
/// `InAppPurchasePaymentService`, configured for the App Store on iOS and
/// Google Play Billing on Android. There is deliberately no other payment
/// rail (card, wallet, web checkout): App Store Guideline 3.1.1 and the
/// Google Play Payments policy both require the store's own billing for
/// digital subscriptions.
///
/// Presentation code depends only on this interface.
abstract interface class PaymentService {
  PaymentProviderKind get provider;

  /// The backend package catalogue, narrowed to what the store can actually
  /// sell right now (packages whose mapped store product exists), priced by
  /// the store.
  Future<Result<List<SubscriptionPackage>>> getAvailablePlans();

  /// Runs the full purchase for [plan] and resolves once the store has a
  /// terminal answer. Never throws — every failure mode maps to an outcome.
  Future<PurchaseOutcome> purchaseSubscription(SubscriptionPlan plan);

  /// Re-establishes entitlement for an existing purchase on this account
  /// ("Restore Purchases"). Resolves [PurchaseSucceeded] when the backend
  /// reports an active subscription afterwards.
  Future<PurchaseOutcome> restorePurchases();

  /// Asks the store to redeliver purchases that were paid for but never
  /// recorded with the backend (app killed mid-purchase, slow payment that
  /// completed later). Called once at startup; never throws.
  Future<void> resumeInterruptedPurchases();

  /// Releases any long-lived resources (e.g. the store purchase stream).
  void dispose();
}
