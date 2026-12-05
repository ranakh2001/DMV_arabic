import 'package:dmv/app/di/payment_service_provider.dart';
import 'package:dmv/core/utils/result.dart';
import 'package:dmv/features/payment/domain/entities/subscription_status.dart';
import 'package:dmv/features/payment/domain/services/payment_service.dart';
import 'package:dmv/features/payment/domain/usecases/get_subscription_status_usecase.dart';
import 'package:dmv/features/payment/presentation/providers/payment_data_providers.dart';
import 'package:dmv/features/payment/presentation/providers/payment_provider.dart';
import 'package:dmv/features/subscription/domain/entities/subscription_plan.dart';
import 'package:dmv/features/subscription/presentation/providers/subscription_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../../helpers/fake_payment_service.dart';

class MockGetSubscriptionStatusUsecase extends Mock
    implements GetSubscriptionStatusUsecase {}

const plan = SubscriptionPlan(
  id: 7,
  title: 'Monthly',
  periodSuffix: '/ 30 days',
  price: 9.99,
  featureLabels: [],
  durationDays: 30,
);

void main() {
  late FakePaymentService service;
  late MockGetSubscriptionStatusUsecase statusUsecase;
  late ProviderContainer container;
  late List<PaymentStatus> statuses;

  setUp(() {
    service = FakePaymentService();
    statusUsecase = MockGetSubscriptionStatusUsecase();
    when(() => statusUsecase.call()).thenAnswer(
      (_) async =>
          const Result.success(SubscriptionStatus(hasActiveSubscription: true)),
    );

    container = ProviderContainer(
      overrides: [
        paymentServiceProvider.overrideWithValue(service),
        getSubscriptionStatusUsecaseProvider.overrideWithValue(statusUsecase),
      ],
    );
    statuses = [];
    container.listen<PaymentState>(
      paymentControllerProvider,
      (_, next) => statuses.add(next.status),
    );
  });

  tearDown(() => container.dispose());

  PaymentController controller() =>
      container.read(paymentControllerProvider.notifier);

  group('purchaseViaStore', () {
    test('purchaseViaStore → processing → activating → success and activates '
        'the subscription', () async {
      await controller().purchaseViaStore(plan: plan);

      expect(service.purchaseCalls, [plan]);
      expect(statuses, [
        PaymentStatus.processing,
        PaymentStatus.activating,
        PaymentStatus.success,
      ]);
      final state = container.read(paymentControllerProvider);
      expect(state.activationPending, isFalse);
      expect(container.read(subscriptionProvider).isSubscribed, isTrue);
      expect(container.read(subscriptionProvider).activePlan, plan);
    });

    test('cancel → back to idle, nothing activated', () async {
      service.purchaseOutcome = const PurchaseCanceled();

      await controller().purchaseViaStore(plan: plan);

      expect(statuses, [PaymentStatus.processing, PaymentStatus.idle]);
      expect(container.read(subscriptionProvider).isSubscribed, isFalse);
      verifyNever(() => statusUsecase.call());
    });

    test('failure → failure state carrying the provider message', () async {
      service.purchaseOutcome = const PurchaseFailed(message: 'declined');

      await controller().purchaseViaStore(plan: plan);

      expect(statuses, [PaymentStatus.processing, PaymentStatus.failure]);
      expect(
        container.read(paymentControllerProvider).errorMessage,
        'declined',
      );
      verifyNever(() => statusUsecase.call());
    });

    test('success but backend not active yet → success with '
        'activationPending after 3 polls', () async {
      when(() => statusUsecase.call()).thenAnswer(
        (_) async => const Result.success(
          SubscriptionStatus(hasActiveSubscription: false),
        ),
      );

      await controller().purchaseViaStore(plan: plan);

      verify(() => statusUsecase.call()).called(3);
      final state = container.read(paymentControllerProvider);
      expect(state.isSuccess, isTrue);
      expect(state.activationPending, isTrue);
      // Optimistic activation still happens, as before.
      expect(container.read(subscriptionProvider).isSubscribed, isTrue);
    });

    test('dismissError returns to idle', () async {
      service.purchaseOutcome = const PurchaseFailed(message: 'x');
      await controller().purchaseViaStore(plan: plan);

      controller().dismissError();

      expect(
        container.read(paymentControllerProvider).status,
        PaymentStatus.idle,
      );
    });
  });

  group('already subscribed / restore', () {
    test('purchaseViaStore refuses when already subscribed, without '
        'calling the store', () async {
      container.read(subscriptionProvider.notifier).activate(plan);

      await controller().purchaseViaStore(plan: plan);

      expect(service.purchaseCalls, isEmpty);
      expect(container.read(paymentControllerProvider).isFailure, isTrue);
    });

    test(
      'restorePurchases success → re-hydrates from backend → success',
      () async {
        await controller().restorePurchases();

        expect(service.restoreCalls, 1);
        expect(statuses, [
          PaymentStatus.processing,
          PaymentStatus.activating,
          PaymentStatus.success,
        ]);
        expect(container.read(subscriptionProvider).isSubscribed, isTrue);
        expect(
          container.read(paymentControllerProvider).activationPending,
          isFalse,
        );
      },
    );

    test('restorePurchases failure → failure state with message', () async {
      service.restoreOutcome = const PurchaseFailed(message: 'nothing');

      await controller().restorePurchases();

      expect(statuses, [PaymentStatus.processing, PaymentStatus.failure]);
      expect(container.read(paymentControllerProvider).errorMessage, 'nothing');
    });
  });
}
