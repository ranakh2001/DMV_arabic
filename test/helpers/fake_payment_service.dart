import 'package:dmv/core/utils/result.dart';
import 'package:dmv/features/payment/domain/services/payment_service.dart';
import 'package:dmv/features/subscription/domain/entities/subscription_package.dart';
import 'package:dmv/features/subscription/domain/entities/subscription_plan.dart';

/// Scripted [PaymentService]: records what it was asked to do and answers
/// with preset outcomes. [provider] picks which store it pretends to be.
class FakePaymentService implements PaymentService {
  FakePaymentService({this.provider = PaymentProviderKind.googlePlayBilling});

  @override
  final PaymentProviderKind provider;

  PurchaseOutcome purchaseOutcome = const PurchaseSucceeded();
  PurchaseOutcome restoreOutcome = const PurchaseSucceeded();
  final List<SubscriptionPlan> purchaseCalls = [];
  int restoreCalls = 0;
  int resumeCalls = 0;

  @override
  Future<Result<List<SubscriptionPackage>>> getAvailablePlans() async =>
      const Result.success([]);

  @override
  Future<PurchaseOutcome> purchaseSubscription(SubscriptionPlan plan) async {
    purchaseCalls.add(plan);
    return purchaseOutcome;
  }

  @override
  Future<PurchaseOutcome> restorePurchases() async {
    restoreCalls++;
    return restoreOutcome;
  }

  @override
  Future<void> resumeInterruptedPurchases() async => resumeCalls++;

  @override
  void dispose() {}
}
