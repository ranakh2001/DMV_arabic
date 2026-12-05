import 'package:dio/dio.dart';
import 'package:dmv/core/constants/api_constants.dart';
import 'package:dmv/core/errors/exceptions.dart';
import 'package:dmv/core/payment/store_platform.dart';
import 'package:dmv/features/apple_iap/data/datasources/apple_iap_remote_data_source.dart';
import 'package:flutter_test/flutter_test.dart';

/// Pins the request contract the backend implements (see
/// `docs/backend/google-play-billing-server-side.md`).
void main() {
  late List<RequestOptions> requests;
  late Map<String, dynamic> reply;
  late AppleIapRemoteDataSource remote;

  setUp(() {
    requests = [];
    reply = {'success': true};
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            requests.add(options);
            handler.resolve(
              Response(requestOptions: options, data: reply, statusCode: 200),
            );
          },
        ),
      );
    remote = AppleIapRemoteDataSource(dio);
  });

  test('Google Play verify sends platform android and the purchase '
      'token', () async {
    await remote.verifyPurchase(
      platform: StorePlatform.googlePlay,
      transactionId: 'GPA.1',
      productId: 'com.dmv.us.monthly',
      receiptData: 'token-123',
    );

    expect(requests.single.path, ApiConstants.subscriptionVerify);
    expect(requests.single.data, {
      'transaction_id': 'GPA.1',
      'product_id': 'com.dmv.us.monthly',
      'receipt_data': 'token-123',
      'platform': 'android',
      'purchase_token': 'token-123',
    });
  });

  test('Google Play submit goes to /subscriptions/google-play', () async {
    await remote.submitPurchase(
      platform: StorePlatform.googlePlay,
      transactionId: 'GPA.1',
      productId: 'com.dmv.us.monthly',
      receiptData: 'token-123',
    );

    expect(requests.single.path, ApiConstants.subscriptionGooglePlay);
    expect(requests.single.data, {
      'transaction_id': 'GPA.1',
      'product_id': 'com.dmv.us.monthly',
      'purchase_token': 'token-123',
    });
  });

  test('App Store requests are unchanged (platform ios, /apple-iap, no '
      'purchase token)', () async {
    await remote.verifyPurchase(
      platform: StorePlatform.appStore,
      transactionId: '1000',
      productId: 'com.dmv.us.monthly',
      receiptData: 'receipt',
    );
    await remote.submitPurchase(
      platform: StorePlatform.appStore,
      transactionId: '1000',
      productId: 'com.dmv.us.monthly',
      receiptData: 'receipt',
    );

    expect(requests[0].data, {
      'transaction_id': '1000',
      'product_id': 'com.dmv.us.monthly',
      'receipt_data': 'receipt',
      'platform': 'ios',
    });
    expect(requests[1].path, ApiConstants.subscriptionAppleIap);
    expect(requests[1].data, {
      'transaction_id': '1000',
      'product_id': 'com.dmv.us.monthly',
    });
  });

  test('success: false throws with the backend message', () async {
    reply = {'success': false, 'message': 'مرفوض'};

    expect(
      () => remote.submitPurchase(
        platform: StorePlatform.googlePlay,
        transactionId: 'GPA.1',
        productId: 'com.dmv.us.monthly',
        receiptData: 'token',
      ),
      throwsA(
        isA<ServerException>().having((e) => e.messageAr, 'messageAr', 'مرفوض'),
      ),
    );
  });
}
