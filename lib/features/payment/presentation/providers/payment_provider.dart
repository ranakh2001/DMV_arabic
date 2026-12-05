import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../app/di/payment_service_provider.dart';
import '../../../../core/localization/strings_ar.dart' show stringsAr;
import '../../../subscription/domain/entities/subscription_plan.dart';
import '../../../subscription/presentation/providers/subscription_provider.dart';
import '../../domain/services/payment_service.dart';
import '../state/payment_state.dart';
import 'payment_data_providers.dart';

export '../state/payment_state.dart';

/// Drives the subscription checkout against the store-backed
/// [PaymentService] (Apple In-App Purchase on iOS, Google Play Billing on
/// Android) and then polls `/subscriptions/status` until the backend
/// confirms activation.
class PaymentController extends Notifier<PaymentState> {
  static const _pollInterval = Duration(seconds: 1);
  static const _maxPollAttempts = 3;

  @override
  PaymentState build() => const PaymentState();

  /// Buys the store product mapped to [plan] — see `StoreCheckoutScreen`.
  Future<void> purchaseViaStore({required SubscriptionPlan plan}) async {
    if (ref.read(subscriptionProvider).isSubscribed) {
      state = PaymentState(
        status: PaymentStatus.failure,
        errorMessage: stringsAr['iap.error.already_subscribed'],
      );
      return;
    }
    state = const PaymentState(status: PaymentStatus.processing);

    final outcome = await ref
        .read(paymentServiceProvider)
        .purchaseSubscription(plan);

    switch (outcome) {
      case PurchaseCanceled():
        // User dismissed the store sheet — no charge happened, back to idle.
        state = const PaymentState();
      case PurchaseFailed(:final message):
        state = PaymentState(
          status: PaymentStatus.failure,
          errorMessage: message,
        );
      case PurchaseSucceeded():
        await _finishAfterConfirm(plan: plan);
    }
  }

  /// "Restore Purchases". Re-hydrates the subscription from the backend once
  /// the provider reports success.
  Future<void> restorePurchases() async {
    state = const PaymentState(status: PaymentStatus.processing);

    final outcome = await ref.read(paymentServiceProvider).restorePurchases();
    switch (outcome) {
      case PurchaseCanceled():
        state = const PaymentState();
      case PurchaseFailed(:final message):
        state = PaymentState(
          status: PaymentStatus.failure,
          errorMessage: message,
        );
      case PurchaseSucceeded():
        state = const PaymentState(status: PaymentStatus.activating);
        await ref.read(subscriptionProvider.notifier).hydrate();
        state = PaymentState(
          status: PaymentStatus.success,
          activationPending: !ref.read(subscriptionProvider).isSubscribed,
        );
    }
  }

  Future<void> _finishAfterConfirm({required SubscriptionPlan plan}) async {
    // The store confirmed and the backend recorded it — poll for activation.
    state = const PaymentState(status: PaymentStatus.activating);
    final activated = await _pollUntilActive();

    ref.read(subscriptionProvider.notifier).activate(plan);

    state = PaymentState(
      status: PaymentStatus.success,
      activationPending: !activated,
    );
  }

  Future<bool> _pollUntilActive() async {
    for (var attempt = 0; attempt < _maxPollAttempts; attempt++) {
      await Future<void>.delayed(_pollInterval);
      final status =
          (await ref.read(getSubscriptionStatusUsecaseProvider).call())
              .valueOrNull;
      if (status != null && status.hasActiveSubscription) return true;
    }
    return false;
  }

  /// Returns to [PaymentStatus.idle] after the screen has surfaced the error.
  void dismissError() => state = const PaymentState();
}

final paymentControllerProvider =
    NotifierProvider<PaymentController, PaymentState>(PaymentController.new);
