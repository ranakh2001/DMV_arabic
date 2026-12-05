import '../../../../core/errors/exceptions.dart';
import '../../../../core/errors/failure.dart';
import '../../../../core/payment/store_platform.dart';
import '../../../../core/utils/result.dart';
import '../../domain/repositories/apple_iap_repository.dart';
import '../datasources/apple_iap_remote_data_source.dart';

class AppleIapRepositoryImpl implements AppleIapRepository {
  const AppleIapRepositoryImpl({required AppleIapRemoteDataSource remote})
    : _remote = remote;

  final AppleIapRemoteDataSource _remote;

  @override
  Future<Result<String>> getAccountToken() => _guard(_remote.getAccountToken);

  @override
  Future<Result<void>> verifyPurchase({
    required StorePlatform platform,
    required String transactionId,
    required String productId,
    required String receiptData,
  }) => _guard(
    () => _remote.verifyPurchase(
      platform: platform,
      transactionId: transactionId,
      productId: productId,
      receiptData: receiptData,
    ),
  );

  @override
  Future<Result<void>> submitPurchase({
    required StorePlatform platform,
    required String transactionId,
    required String productId,
    required String receiptData,
  }) => _guard(
    () => _remote.submitPurchase(
      platform: platform,
      transactionId: transactionId,
      productId: productId,
      receiptData: receiptData,
    ),
  );

  /// Maps [ServerException] to [ApiFailure] (keeping the status code, which
  /// the purchase service uses to tell a definitive 4xx rejection from a
  /// retryable error) and anything else to [NetworkFailure].
  Future<Result<T>> _guard<T>(Future<T> Function() call) async {
    try {
      return Result.success(await call());
    } on ServerException catch (e) {
      return Result.failure(
        ApiFailure(
          messageAr: e.messageAr,
          messageEn: e.messageEn,
          statusCode: e.statusCode,
          errorCode: e.errorCode,
        ),
      );
    } catch (_) {
      return Result.failure(const NetworkFailure());
    }
  }
}
