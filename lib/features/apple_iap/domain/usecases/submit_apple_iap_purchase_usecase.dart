import '../../../../core/payment/store_platform.dart';
import '../../../../core/utils/result.dart';
import '../repositories/apple_iap_repository.dart';

class SubmitAppleIapPurchaseUsecase {
  const SubmitAppleIapPurchaseUsecase(this._repository);

  final AppleIapRepository _repository;

  Future<Result<void>> call({
    required StorePlatform platform,
    required String transactionId,
    required String productId,
    required String receiptData,
  }) => _repository.submitPurchase(
    platform: platform,
    transactionId: transactionId,
    productId: productId,
    receiptData: receiptData,
  );
}
