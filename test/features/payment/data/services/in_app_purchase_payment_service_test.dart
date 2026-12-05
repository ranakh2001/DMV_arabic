import 'dart:async';

import 'package:dmv/core/errors/failure.dart';
import 'package:dmv/core/payment/store_platform.dart';
import 'package:dmv/core/utils/result.dart';
import 'package:dmv/features/apple_iap/domain/repositories/apple_iap_repository.dart';
import 'package:dmv/features/payment/data/services/in_app_purchase_payment_service.dart';
import 'package:dmv/features/payment/data/services/store_transaction_recorder.dart';
import 'package:dmv/features/payment/domain/entities/subscription_status.dart';
import 'package:dmv/features/payment/domain/repositories/payment_repository.dart';
import 'package:dmv/features/payment/domain/services/payment_service.dart';
import 'package:dmv/features/subscription/domain/entities/subscription_package.dart';
import 'package:dmv/features/subscription/domain/entities/subscription_plan.dart';
import 'package:dmv/features/subscription/domain/repositories/subscription_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:mocktail/mocktail.dart';

class MockInAppPurchase extends Mock implements InAppPurchase {}

class MockAppleIapRepository extends Mock implements AppleIapRepository {}

class MockPaymentRepository extends Mock implements PaymentRepository {}

class MockSubscriptionRepository extends Mock
    implements SubscriptionRepository {}

class _FakePurchaseParam extends Fake implements PurchaseParam {}

class _FakePurchaseDetails extends Fake implements PurchaseDetails {}

const monthlyId = 'com.dmv.us.monthly';
const sixMonthsId = 'com.dmv.us.sixmonths';

const monthlyPlan = SubscriptionPlan(
  id: 1,
  title: 'Monthly',
  periodSuffix: '/ 30 days',
  price: 9.99,
  featureLabels: [],
  durationDays: 30,
);

ProductDetails product(String id) => ProductDetails(
  id: id,
  title: id,
  description: id,
  price: r'$9.99',
  rawPrice: 9.99,
  currencyCode: 'USD',
);

PurchaseDetails purchase(
  PurchaseStatus status, {
  String productId = monthlyId,
  String? transactionId = 'txn-1',
  bool pendingComplete = true,
  IAPError? error,
}) =>
    PurchaseDetails(
        purchaseID: transactionId,
        productID: productId,
        verificationData: PurchaseVerificationData(
          localVerificationData: 'local',
          serverVerificationData: 'receipt-data',
          source: 'app_store',
        ),
        transactionDate: '0',
        status: status,
      )
      ..pendingCompletePurchase = pendingComplete
      ..error = error;

void main() {
  late MockInAppPurchase store;
  late MockAppleIapRepository iapRepo;
  late MockPaymentRepository paymentRepo;
  late MockSubscriptionRepository subscriptionRepo;
  late StreamController<List<PurchaseDetails>> purchases;
  late InAppPurchasePaymentService service;

  InAppPurchasePaymentService buildService(
    StorePlatform platform, {
    ConsumePurchase? consumePurchase,
  }) => InAppPurchasePaymentService(
    platform: platform,
    store: store,
    iapRepository: iapRepo,
    paymentRepository: paymentRepo,
    subscriptionRepository: subscriptionRepo,
    consumePurchase: consumePurchase,
    restoreGracePeriod: Duration.zero,
  );

  setUpAll(() {
    registerFallbackValue(_FakePurchaseParam());
    registerFallbackValue(_FakePurchaseDetails());
    registerFallbackValue(StorePlatform.appStore);
  });

  setUp(() {
    store = MockInAppPurchase();
    iapRepo = MockAppleIapRepository();
    paymentRepo = MockPaymentRepository();
    subscriptionRepo = MockSubscriptionRepository();
    purchases = StreamController<List<PurchaseDetails>>.broadcast();

    when(() => store.purchaseStream).thenAnswer((_) => purchases.stream);
    when(() => store.isAvailable()).thenAnswer((_) async => true);
    when(() => store.queryProductDetails(any())).thenAnswer((invocation) async {
      final ids = invocation.positionalArguments.first as Set<String>;
      return ProductDetailsResponse(
        productDetails: ids.map(product).toList(),
        notFoundIDs: const [],
      );
    });
    when(
      () => store.buyNonConsumable(purchaseParam: any(named: 'purchaseParam')),
    ).thenAnswer((_) async => true);
    when(() => store.completePurchase(any())).thenAnswer((_) async {});
    when(() => store.restorePurchases()).thenAnswer((_) async {});

    when(() => iapRepo.getAccountToken()).thenAnswer(
      (_) async => const Result.success('550e8400-e29b-41d4-a716-446655440000'),
    );
    when(
      () => iapRepo.verifyPurchase(
        platform: any(named: 'platform'),
        transactionId: any(named: 'transactionId'),
        productId: any(named: 'productId'),
        receiptData: any(named: 'receiptData'),
      ),
    ).thenAnswer((_) async => const Result.success(null));
    when(
      () => iapRepo.submitPurchase(
        platform: any(named: 'platform'),
        transactionId: any(named: 'transactionId'),
        productId: any(named: 'productId'),
        receiptData: any(named: 'receiptData'),
      ),
    ).thenAnswer((_) async => const Result.success(null));

    service = buildService(StorePlatform.appStore);
  });

  tearDown(() async {
    service.dispose();
    await purchases.close();
  });

  /// Starts a purchase and waits until the StoreKit buy call has been made,
  /// i.e. the service is now waiting on the purchase stream.
  Future<Future<PurchaseOutcome>> startPurchase() async {
    final future = service.purchaseSubscription(monthlyPlan);
    await untilCalled(
      () => store.buyNonConsumable(purchaseParam: any(named: 'purchaseParam')),
    );
    return future;
  }

  group('purchaseSubscription', () {
    test('maps plan duration to the App Store product and passes the '
        'account token as applicationUserName', () async {
      final future = await startPurchase();

      final param =
          verify(
                () => store.buyNonConsumable(
                  purchaseParam: captureAny(named: 'purchaseParam'),
                ),
              ).captured.single
              as PurchaseParam;
      expect(param.productDetails.id, monthlyId);
      expect(param.applicationUserName, '550e8400-e29b-41d4-a716-446655440000');
      verify(() => store.queryProductDetails({monthlyId})).called(1);

      purchases.add([purchase(PurchaseStatus.purchased)]);
      await future;
    });

    test('a 180 day plan buys com.dmv.us.sixmonths; an unmapped duration is '
        'refused without touching StoreKit', () async {
      final refused = await service.purchaseSubscription(
        const SubscriptionPlan(
          id: 3,
          title: 'Quarterly',
          periodSuffix: '/ 90 days',
          price: 24.99,
          featureLabels: [],
          durationDays: 90,
        ),
      );
      expect(refused, isA<PurchaseFailed>());
      verifyNever(() => store.queryProductDetails(any()));

      unawaited(
        service.purchaseSubscription(
          const SubscriptionPlan(
            id: 2,
            title: '6 months',
            periodSuffix: '/ 180 days',
            price: 39.99,
            featureLabels: [],
            durationDays: 180,
          ),
        ),
      );
      await untilCalled(
        () =>
            store.buyNonConsumable(purchaseParam: any(named: 'purchaseParam')),
      );
      verify(() => store.queryProductDetails({sixMonthsId})).called(1);
    });

    test(
      'purchased → verifies, records, completes, PurchaseSucceeded',
      () async {
        final future = await startPurchase();
        final details = purchase(PurchaseStatus.purchased);
        purchases.add([details]);

        expect(await future, isA<PurchaseSucceeded>());
        verifyInOrder([
          () => iapRepo.verifyPurchase(
            platform: StorePlatform.appStore,
            transactionId: 'txn-1',
            productId: monthlyId,
            receiptData: 'receipt-data',
          ),
          () => iapRepo.submitPurchase(
            platform: StorePlatform.appStore,
            transactionId: 'txn-1',
            productId: monthlyId,
            receiptData: 'receipt-data',
          ),
          () => store.completePurchase(details),
        ]);
      },
    );

    test('canceled → PurchaseCanceled, transaction completed, no backend '
        'calls', () async {
      final future = await startPurchase();
      final details = purchase(PurchaseStatus.canceled);
      purchases.add([details]);

      expect(await future, isA<PurchaseCanceled>());
      verify(() => store.completePurchase(details)).called(1);
      verifyNever(
        () => iapRepo.verifyPurchase(
          platform: any(named: 'platform'),
          transactionId: any(named: 'transactionId'),
          productId: any(named: 'productId'),
          receiptData: any(named: 'receiptData'),
        ),
      );
    });

    test('error → PurchaseFailed carrying the StoreKit message', () async {
      final future = await startPurchase();
      purchases.add([
        purchase(
          PurchaseStatus.error,
          error: IAPError(
            source: 'app_store',
            code: 'payment_invalid',
            message: 'Payment invalid',
          ),
        ),
      ]);

      final outcome = await future;
      expect(outcome, isA<PurchaseFailed>());
      expect((outcome as PurchaseFailed).message, 'Payment invalid');
    });

    test('pending releases the caller with an explanation; the later '
        'purchased update is still recorded', () async {
      final future = await startPurchase();
      purchases.add([purchase(PurchaseStatus.pending, pendingComplete: false)]);

      final outcome = await future;
      expect(outcome, isA<PurchaseFailed>());
      expect((outcome as PurchaseFailed).message, isNotEmpty);

      final details = purchase(PurchaseStatus.purchased);
      purchases.add([details]);
      await untilCalled(() => store.completePurchase(details));
      verify(
        () => iapRepo.submitPurchase(
          platform: StorePlatform.appStore,
          transactionId: 'txn-1',
          productId: monthlyId,
          receiptData: 'receipt-data',
        ),
      ).called(1);
    });

    test('verify network failure → PurchaseFailed and the transaction is '
        'left unfinished for retry on next launch', () async {
      when(
        () => iapRepo.verifyPurchase(
          platform: any(named: 'platform'),
          transactionId: any(named: 'transactionId'),
          productId: any(named: 'productId'),
          receiptData: any(named: 'receiptData'),
        ),
      ).thenAnswer((_) async => const Result.failure(NetworkFailure()));

      final future = await startPurchase();
      final details = purchase(PurchaseStatus.purchased);
      purchases.add([details]);

      expect(await future, isA<PurchaseFailed>());
      verifyNever(() => store.completePurchase(details));
      verifyNever(
        () => iapRepo.submitPurchase(
          platform: any(named: 'platform'),
          transactionId: any(named: 'transactionId'),
          productId: any(named: 'productId'),
          receiptData: any(named: 'receiptData'),
        ),
      );
    });

    test('backend 4xx rejection → PurchaseFailed with backend message and '
        'the transaction IS completed (no endless redelivery)', () async {
      when(
        () => iapRepo.submitPurchase(
          platform: any(named: 'platform'),
          transactionId: any(named: 'transactionId'),
          productId: any(named: 'productId'),
          receiptData: any(named: 'receiptData'),
        ),
      ).thenAnswer(
        (_) async => const Result.failure(
          ApiFailure(messageAr: 'مرفوض', statusCode: 422),
        ),
      );

      final future = await startPurchase();
      final details = purchase(PurchaseStatus.purchased);
      purchases.add([details]);

      final outcome = await future;
      expect((outcome as PurchaseFailed).message, 'مرفوض');
      verify(() => store.completePurchase(details)).called(1);
    });

    test(
      'store unavailable → PurchaseFailed before any StoreKit call',
      () async {
        when(() => store.isAvailable()).thenAnswer((_) async => false);

        final outcome = await service.purchaseSubscription(monthlyPlan);

        expect(outcome, isA<PurchaseFailed>());
        verifyNever(() => store.queryProductDetails(any()));
      },
    );

    test(
      'product not on the App Store → PurchaseFailed, nothing bought',
      () async {
        when(() => store.queryProductDetails(any())).thenAnswer(
          (_) async => ProductDetailsResponse(
            productDetails: const [],
            notFoundIDs: const [monthlyId],
          ),
        );

        final outcome = await service.purchaseSubscription(monthlyPlan);

        expect(outcome, isA<PurchaseFailed>());
        verifyNever(
          () => store.buyNonConsumable(
            purchaseParam: any(named: 'purchaseParam'),
          ),
        );
      },
    );

    test('account-token failure does not block the purchase — StoreKit is '
        'still asked to buy, without an applicationUserName', () async {
      when(() => iapRepo.getAccountToken()).thenAnswer(
        (_) async => const Result.failure(ApiFailure(messageAr: 'no token')),
      );

      final future = await startPurchase();
      final param =
          verify(
                () => store.buyNonConsumable(
                  purchaseParam: captureAny(named: 'purchaseParam'),
                ),
              ).captured.single
              as PurchaseParam;
      expect(param.applicationUserName, isNull);

      purchases.add([purchase(PurchaseStatus.purchased)]);
      expect(await future, isA<PurchaseSucceeded>());
    });

    test('a malformed account token is dropped rather than passed to '
        'StoreKit', () async {
      when(
        () => iapRepo.getAccountToken(),
      ).thenAnswer((_) async => const Result.success('not-a-uuid'));

      final future = await startPurchase();
      final param =
          verify(
                () => store.buyNonConsumable(
                  purchaseParam: captureAny(named: 'purchaseParam'),
                ),
              ).captured.single
              as PurchaseParam;
      expect(param.applicationUserName, isNull);

      purchases.add([purchase(PurchaseStatus.purchased)]);
      await future;
    });

    test('buy call refused by StoreKit → PurchaseFailed and no pending '
        'purchase left behind', () async {
      when(
        () =>
            store.buyNonConsumable(purchaseParam: any(named: 'purchaseParam')),
      ).thenAnswer((_) async => false);

      expect(
        await service.purchaseSubscription(monthlyPlan),
        isA<PurchaseFailed>(),
      );

      // A second attempt must not be blocked by a stale pending purchase.
      when(
        () =>
            store.buyNonConsumable(purchaseParam: any(named: 'purchaseParam')),
      ).thenAnswer((_) async => true);
      final future = await startPurchase();
      purchases.add([purchase(PurchaseStatus.canceled)]);
      expect(await future, isA<PurchaseCanceled>());
    });

    test('a second purchase while one is in flight is refused', () async {
      final first = await startPurchase();

      final second = await service.purchaseSubscription(monthlyPlan);
      expect(second, isA<PurchaseFailed>());

      purchases.add([purchase(PurchaseStatus.canceled)]);
      await first;
    });

    test('an update for a different product does not settle the pending '
        'purchase', () async {
      final future = await startPurchase();
      purchases.add([
        purchase(PurchaseStatus.canceled, productId: sixMonthsId),
      ]);
      await Future<void>.delayed(Duration.zero);

      var resolved = false;
      unawaited(future.then((_) => resolved = true));
      await Future<void>.delayed(Duration.zero);
      expect(resolved, isFalse);

      purchases.add([purchase(PurchaseStatus.purchased)]);
      expect(await future, isA<PurchaseSucceeded>());
    });
  });

  group('purchase stream (no caller waiting)', () {
    test('a purchased transaction replayed by StoreKit is verified, '
        'recorded and completed', () async {
      final details = purchase(
        PurchaseStatus.purchased,
        transactionId: 'txn-old',
      );
      purchases.add([details]);
      await untilCalled(() => store.completePurchase(details));

      verify(
        () => iapRepo.verifyPurchase(
          platform: StorePlatform.appStore,
          transactionId: 'txn-old',
          productId: monthlyId,
          receiptData: 'receipt-data',
        ),
      ).called(1);
      verify(
        () => iapRepo.submitPurchase(
          platform: StorePlatform.appStore,
          transactionId: 'txn-old',
          productId: monthlyId,
          receiptData: 'receipt-data',
        ),
      ).called(1);
    });

    test('a stray error / canceled transaction is just completed', () async {
      final details = purchase(PurchaseStatus.error);
      purchases.add([details]);
      await untilCalled(() => store.completePurchase(details));

      verifyNever(
        () => iapRepo.verifyPurchase(
          platform: any(named: 'platform'),
          transactionId: any(named: 'transactionId'),
          productId: any(named: 'productId'),
          receiptData: any(named: 'receiptData'),
        ),
      );
    });
  });

  group('restorePurchases', () {
    test('triggers the StoreKit restore and succeeds when the backend '
        'reports an active subscription', () async {
      when(() => paymentRepo.getSubscriptionStatus()).thenAnswer(
        (_) async => const Result.success(
          SubscriptionStatus(hasActiveSubscription: true),
        ),
      );

      expect(await service.restorePurchases(), isA<PurchaseSucceeded>());
      verify(() => store.restorePurchases()).called(1);
    });

    test('fails when the backend has no active subscription', () async {
      when(() => paymentRepo.getSubscriptionStatus()).thenAnswer(
        (_) async => const Result.success(
          SubscriptionStatus(hasActiveSubscription: false),
        ),
      );

      expect(await service.restorePurchases(), isA<PurchaseFailed>());
    });

    test('a StoreKit restore error still falls through to the backend '
        'check', () async {
      when(() => store.restorePurchases()).thenThrow(Exception('boom'));
      when(() => paymentRepo.getSubscriptionStatus()).thenAnswer(
        (_) async => const Result.success(
          SubscriptionStatus(hasActiveSubscription: true),
        ),
      );

      expect(await service.restorePurchases(), isA<PurchaseSucceeded>());
    });
  });

  group('Google Play Billing (Android)', () {
    late List<PurchaseDetails> consumed;
    late bool consumeOk;

    setUp(() {
      service.dispose();
      consumed = [];
      consumeOk = true;
      service = buildService(
        StorePlatform.googlePlay,
        consumePurchase: (p) async {
          consumed.add(p);
          return consumeOk;
        },
      );
    });

    PurchaseDetails playPurchase({String? orderId = 'GPA.1234'}) =>
        purchase(PurchaseStatus.purchased, transactionId: orderId);

    test('reports the Google Play provider', () {
      expect(service.provider, PaymentProviderKind.googlePlayBilling);
      final appStore = buildService(StorePlatform.appStore);
      addTearDown(appStore.dispose);
      expect(appStore.provider, PaymentProviderKind.appleInAppPurchase);
    });

    test('purchased → verify + record with the Play purchase token, then '
        'consumed (not just acknowledged)', () async {
      final future = await startPurchase();
      final details = playPurchase();
      purchases.add([details]);

      expect(await future, isA<PurchaseSucceeded>());
      verifyInOrder([
        () => iapRepo.verifyPurchase(
          platform: StorePlatform.googlePlay,
          transactionId: 'GPA.1234',
          productId: monthlyId,
          receiptData: 'receipt-data',
        ),
        () => iapRepo.submitPurchase(
          platform: StorePlatform.googlePlay,
          transactionId: 'GPA.1234',
          productId: monthlyId,
          receiptData: 'receipt-data',
        ),
      ]);
      expect(consumed, [details]);
      verifyNever(() => store.completePurchase(details));
    });

    test('a failed consume still acknowledges the purchase so Play does not '
        'auto-refund it', () async {
      consumeOk = false;
      final future = await startPurchase();
      final details = playPurchase();
      purchases.add([details]);

      expect(await future, isA<PurchaseSucceeded>());
      verify(() => store.completePurchase(details)).called(1);
    });

    test('backend 4xx rejection → neither consumed nor acknowledged, so Play '
        'refunds it automatically', () async {
      when(
        () => iapRepo.verifyPurchase(
          platform: any(named: 'platform'),
          transactionId: any(named: 'transactionId'),
          productId: any(named: 'productId'),
          receiptData: any(named: 'receiptData'),
        ),
      ).thenAnswer(
        (_) async => const Result.failure(
          ApiFailure(messageAr: 'مرفوض', statusCode: 422),
        ),
      );
      final future = await startPurchase();
      final details = playPurchase();
      purchases.add([details]);

      expect(((await future) as PurchaseFailed).message, 'مرفوض');
      expect(consumed, isEmpty);
      verifyNever(() => store.completePurchase(details));
    });

    test('a purchase without an order ID is keyed by its purchase '
        'token', () async {
      final future = await startPurchase();
      purchases.add([playPurchase(orderId: null)]);

      await future;
      verify(
        () => iapRepo.submitPurchase(
          platform: StorePlatform.googlePlay,
          transactionId: 'receipt-data',
          productId: monthlyId,
          receiptData: 'receipt-data',
        ),
      ).called(1);
    });

    test('resumeInterruptedPurchases asks Play to redeliver owned purchases, '
        'which are recorded and consumed', () async {
      await service.resumeInterruptedPurchases();
      verify(() => store.restorePurchases()).called(1);

      final details = purchase(PurchaseStatus.restored, transactionId: 'GPA.9');
      purchases.add([details]);
      await untilCalled(
        () => iapRepo.submitPurchase(
          platform: StorePlatform.googlePlay,
          transactionId: 'GPA.9',
          productId: monthlyId,
          receiptData: 'receipt-data',
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(consumed, [details]);
    });

    test(
      'plan titles use the Play product name without the app name',
      () async {
        when(() => subscriptionRepo.getSubscriptionPackages()).thenAnswer(
          (_) async => const Result.success([
            SubscriptionPackage(
              id: 1,
              nameEn: 'Monthly',
              nameAr: 'شهري',
              durationDays: 30,
              priceUsd: 9.99,
              features: [],
            ),
          ]),
        );
        when(() => store.queryProductDetails(any())).thenAnswer(
          (_) async => ProductDetailsResponse(
            productDetails: GooglePlayProductDetails.fromProductDetails(
              const ProductDetailsWrapper(
                productId: monthlyId,
                productType: ProductType.inapp,
                title: 'اشتراك شهري (DMV بالعربي)',
                name: 'اشتراك شهري',
                description: '',
                oneTimePurchaseOfferDetails: OneTimePurchaseOfferDetailsWrapper(
                  formattedPrice: r'$9.99',
                  priceAmountMicros: 9990000,
                  priceCurrencyCode: 'USD',
                ),
              ),
            ),
            notFoundIDs: const [],
          ),
        );

        final result = (await service.getAvailablePlans()).valueOrNull!;
        expect(result.single.storeTitle, 'اشتراك شهري');
        expect(result.single.storePrice, r'$9.99');
      },
    );
  });

  group('getAvailablePlans', () {
    const packages = [
      SubscriptionPackage(
        id: 1,
        nameEn: 'Monthly',
        nameAr: 'شهري',
        durationDays: 30,
        priceUsd: 9.99,
        features: [],
      ),
      SubscriptionPackage(
        id: 2,
        nameEn: '6 months',
        nameAr: '٦ أشهر',
        durationDays: 180,
        priceUsd: 39.99,
        features: [],
      ),
    ];

    setUp(() {
      when(
        () => subscriptionRepo.getSubscriptionPackages(),
      ).thenAnswer((_) async => const Result.success(packages));
    });

    test('drops packages whose App Store product is missing', () async {
      when(() => store.queryProductDetails(any())).thenAnswer(
        (_) async => ProductDetailsResponse(
          productDetails: [product(monthlyId)],
          notFoundIDs: const [sixMonthsId],
        ),
      );

      final result = await service.getAvailablePlans();

      expect(result.valueOrNull!.map((p) => p.id), [1]);
      verify(
        () => store.queryProductDetails({monthlyId, sixMonthsId}),
      ).called(1);
    });

    test('carries the App Store title and localized price, not the backend '
        'USD price', () async {
      when(() => store.queryProductDetails(any())).thenAnswer(
        (_) async => ProductDetailsResponse(
          productDetails: [
            ProductDetails(
              id: monthlyId,
              title: 'Monthly subscription',
              description: '',
              price: '€8,99',
              rawPrice: 8.99,
              currencyCode: 'EUR',
            ),
            ProductDetails(
              id: sixMonthsId,
              title: '6-month subscription',
              description: '',
              price: '€39,99',
              rawPrice: 39.99,
              currencyCode: 'EUR',
            ),
          ],
          notFoundIDs: const [],
        ),
      );

      final result = (await service.getAvailablePlans()).valueOrNull!;

      expect(result.map((p) => p.storeTitle), [
        'Monthly subscription',
        '6-month subscription',
      ]);
      expect(result.map((p) => p.storePrice), ['€8,99', '€39,99']);
    });

    test('only 30 and 180 day packages are sold; a 90 day package is never '
        'mapped to the 6-month product', () async {
      when(() => subscriptionRepo.getSubscriptionPackages()).thenAnswer(
        (_) async => const Result.success([
          SubscriptionPackage(
            id: 1,
            nameEn: 'Monthly',
            nameAr: 'شهري',
            durationDays: 30,
            priceUsd: 9.99,
            features: [],
          ),
          SubscriptionPackage(
            id: 3,
            nameEn: 'Quarterly',
            nameAr: 'ربع سنوي',
            durationDays: 90,
            priceUsd: 24.99,
            features: [],
          ),
        ]),
      );

      final result = await service.getAvailablePlans();

      expect(result.valueOrNull!.map((p) => p.id), [1]);
    });

    test('fails with a user-facing message when StoreKit reports no products '
        'at all', () async {
      when(() => store.queryProductDetails(any())).thenAnswer(
        (_) async => ProductDetailsResponse(
          productDetails: const [],
          notFoundIDs: const [monthlyId, sixMonthsId],
        ),
      );

      final result = await service.getAvailablePlans();

      expect(result.isFailure, isTrue);
      expect(result.failureOrNull!.messageAr, isNotEmpty);
    });

    test('fails with a user-facing message when the store is unavailable, '
        'without querying products', () async {
      when(() => store.isAvailable()).thenAnswer((_) async => false);

      final result = await service.getAvailablePlans();

      expect(result.isFailure, isTrue);
      expect(result.failureOrNull!.messageAr, isNotEmpty);
      verifyNever(() => store.queryProductDetails(any()));
    });

    test('propagates a backend catalogue failure untouched', () async {
      when(
        () => subscriptionRepo.getSubscriptionPackages(),
      ).thenAnswer((_) async => const Result.failure(NetworkFailure()));

      final result = await service.getAvailablePlans();
      expect(result.isFailure, isTrue);
      verifyNever(() => store.queryProductDetails(any()));
    });
  });
}
