import 'package:dio/dio.dart';
import '../../../../core/constants/api_constants.dart';
import '../../../../core/errors/exceptions.dart';
import '../../../../core/payment/store_platform.dart';

/// Raw HTTP calls for the store checkout flow — Apple In-App Purchase on
/// iOS and Google Play Billing on Android. Mirrors
/// `PaymentRemoteDataSource`'s envelope handling.
class AppleIapRemoteDataSource {
  const AppleIapRemoteDataSource(this._dio);

  final Dio _dio;

  /// Opaque token used as `applicationUserName` on the store purchase
  /// (StoreKit `appAccountToken` / Play `obfuscatedAccountId`), so the
  /// backend can tie the transaction back to this account.
  Future<String> getAccountToken() async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        ApiConstants.subscriptionAppleAccountToken,
      );
      final json = response.data ?? {};
      if (json['success'] != true) {
        throw ServerException(
          messageAr: json['message'] as String? ?? 'تعذر بدء عملية الشراء.',
        );
      }
      final data = json['data'] as Map<String, dynamic>? ?? {};
      final token = data['token'] as String?;
      if (token == null || token.isEmpty) {
        throw const ServerException(messageAr: 'تعذر بدء عملية الشراء.');
      }
      return token;
    } on DioException catch (e) {
      throw _dioToServer(
        e,
        fallback: 'تعذر بدء عملية الشراء. يرجى المحاولة مرة أخرى.',
      );
    }
  }

  /// Asks the backend to validate the store transaction with Apple / Google
  /// before it's treated as real. On Google Play [receiptData] is the
  /// purchase token, also sent explicitly as `purchase_token`.
  Future<void> verifyPurchase({
    required StorePlatform platform,
    required String transactionId,
    required String productId,
    required String receiptData,
  }) => _post(
    ApiConstants.subscriptionVerify,
    data: {
      'transaction_id': transactionId,
      'product_id': productId,
      'receipt_data': receiptData,
      'platform': platform.apiValue,
      if (platform == StorePlatform.googlePlay) 'purchase_token': receiptData,
    },
    fallback: 'تعذر التحقق من عملية الشراء.',
  );

  /// Records the verified purchase and activates the subscription —
  /// `/subscriptions/apple-iap` on iOS, `/subscriptions/google-play` (with
  /// the purchase token) on Android.
  Future<void> submitPurchase({
    required StorePlatform platform,
    required String transactionId,
    required String productId,
    required String receiptData,
  }) {
    final isGooglePlay = platform == StorePlatform.googlePlay;
    return _post(
      isGooglePlay
          ? ApiConstants.subscriptionGooglePlay
          : ApiConstants.subscriptionAppleIap,
      data: {
        'transaction_id': transactionId,
        'product_id': productId,
        if (isGooglePlay) 'purchase_token': receiptData,
      },
      fallback: 'تعذرت عملية الشراء.',
    );
  }

  /// POSTs [data] and throws [ServerException] unless the envelope reports
  /// `success: true`.
  Future<void> _post(
    String path, {
    required Map<String, dynamic> data,
    required String fallback,
  }) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(path, data: data);
      final json = response.data ?? {};
      if (json['success'] != true) {
        throw ServerException(
          messageAr: json['message'] as String? ?? fallback,
        );
      }
    } on DioException catch (e) {
      throw _dioToServer(e, fallback: '$fallback يرجى المحاولة مرة أخرى.');
    }
  }

  ServerException _dioToServer(DioException e, {required String fallback}) {
    final body = e.response?.data;
    final message = body is Map<String, dynamic>
        ? body['message'] as String?
        : null;
    return ServerException(
      messageAr: message ?? fallback,
      statusCode: e.response?.statusCode,
    );
  }
}
