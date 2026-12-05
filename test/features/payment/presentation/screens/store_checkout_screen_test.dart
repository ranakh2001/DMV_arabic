import 'package:dmv/app/di/payment_service_provider.dart';
import 'package:dmv/core/localization/strings_ar.dart';
import 'package:dmv/core/utils/result.dart';
import 'package:dmv/features/payment/domain/entities/subscription_status.dart';
import 'package:dmv/features/payment/domain/services/payment_service.dart';
import 'package:dmv/features/payment/domain/usecases/get_subscription_status_usecase.dart';
import 'package:dmv/features/payment/presentation/providers/payment_data_providers.dart';
import 'package:dmv/features/payment/presentation/screens/payment_success_screen.dart';
import 'package:dmv/features/payment/presentation/screens/store_checkout_screen.dart';
import 'package:dmv/features/payment/presentation/widgets/store_buy_button.dart';
import 'package:dmv/features/subscription/domain/entities/subscription_plan.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../../helpers/fake_payment_service.dart';
import '../../../../helpers/test_app.dart';

class _MockStatusUsecase extends Mock implements GetSubscriptionStatusUsecase {}

const _plan = SubscriptionPlan(
  id: 1,
  title: 'اشتراك شهري',
  periodSuffix: '/ 30 يوم',
  price: 9.99,
  featureLabels: [],
  durationDays: 30,
);

void main() {
  late FakePaymentService service;
  late _MockStatusUsecase statusUsecase;

  setUp(() {
    service = FakePaymentService();
    statusUsecase = _MockStatusUsecase();
    when(() => statusUsecase.call()).thenAnswer(
      (_) async =>
          const Result.success(SubscriptionStatus(hasActiveSubscription: true)),
    );
  });

  /// Pumps the screen on a phone-sized viewport (390 x 900 by default).
  Future<void> pumpScreen(WidgetTester tester, {double width = 390}) async {
    setTestViewport(tester, width, height: 900);
    await tester.pumpWidget(
      testApp(
        const StoreCheckoutScreen(plan: _plan),
        overrides: [
          paymentServiceProvider.overrideWithValue(service),
          getSubscriptionStatusUsecaseProvider.overrideWithValue(statusUsecase),
        ],
      ),
    );
  }

  testWidgets('Google Play: shows the plan and Google Play copy only', (
    tester,
  ) async {
    await pumpScreen(tester);

    expect(find.textContaining(_plan.title), findsOneWidget);
    expect(find.text(stringsAr['iap.google.title']!), findsOneWidget);
    expect(find.text(stringsAr['iap.google.buy_button']!), findsOneWidget);
    expect(find.text(stringsAr['iap.buy_button']!), findsNothing);
    expect(find.byIcon(Icons.shop), findsOneWidget);
    expect(find.text(stringsAr['iap.restore_button']!), findsOneWidget);
    expect(
      Directionality.of(tester.element(find.byType(StoreBuyButton))),
      TextDirection.rtl,
    );
  });

  testWidgets('App Store: shows the Apple copy', (tester) async {
    service = FakePaymentService(
      provider: PaymentProviderKind.appleInAppPurchase,
    );
    await pumpScreen(tester);

    expect(find.text(stringsAr['iap.title']!), findsOneWidget);
    expect(find.text(stringsAr['iap.buy_button']!), findsOneWidget);
    expect(find.byIcon(Icons.apple), findsOneWidget);
  });

  testWidgets('tapping buy purchases the plan and opens the success screen', (
    tester,
  ) async {
    await pumpScreen(tester);

    await tester.tap(find.byType(StoreBuyButton));
    await tester.pump();
    // Activation polling waits 1 s before its first status check.
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    expect(service.purchaseCalls, [_plan]);
    expect(find.byType(PaymentSuccessScreen), findsOneWidget);
  });

  testWidgets('a failed purchase surfaces the message in a snackbar', (
    tester,
  ) async {
    service.purchaseOutcome = const PurchaseFailed(message: 'رسالة خطأ');
    await pumpScreen(tester);

    await tester.tap(find.byType(StoreBuyButton));
    await tester.pump();

    expect(find.text('رسالة خطأ'), findsOneWidget);
    expect(find.byType(StoreCheckoutScreen), findsOneWidget);
  });

  testWidgets('restore purchases calls the store restore', (tester) async {
    service.restoreOutcome = const PurchaseFailed(message: 'لا يوجد');
    await pumpScreen(tester);

    await tester.tap(find.text(stringsAr['iap.restore_button']!));
    await tester.pump();

    expect(service.restoreCalls, 1);
    expect(find.text('لا يوجد'), findsOneWidget);
  });

  for (final width in [360.0, 768.0, 1024.0]) {
    testWidgets('lays out without overflow at width $width', (tester) async {
      await pumpScreen(tester, width: width);

      expect(tester.takeException(), isNull);
      // The test font is much wider than Almarai, so the button may sit
      // below the fold on wide (larger-scaled) layouts — scroll to it.
      await tester.scrollUntilVisible(find.byType(StoreBuyButton), 100);
      expect(find.byType(StoreBuyButton), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
