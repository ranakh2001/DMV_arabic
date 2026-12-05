import '../../../../core/payment/store_platform.dart';
import '../../../../core/utils/result.dart';

/// Backend calls for store purchases (Apple IAP on iOS, Google Play Billing
/// on Android). [StorePlatform] selects the verification / activation path.
abstract class AppleIapRepository {
  Future<Result<String>> getAccountToken();

  Future<Result<void>> verifyPurchase({
    required StorePlatform platform,
    required String transactionId,
    required String productId,
    required String receiptData,
  });

  Future<Result<void>> submitPurchase({
    required StorePlatform platform,
    required String transactionId,
    required String productId,
    required String receiptData,
  });
}
