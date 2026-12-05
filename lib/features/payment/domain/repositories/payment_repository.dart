import '../../../../core/utils/result.dart';
import '../entities/subscription_history_entry.dart';
import '../entities/subscription_status.dart';

abstract interface class PaymentRepository {
  Future<Result<SubscriptionStatus>> getSubscriptionStatus();

  Future<Result<List<SubscriptionHistoryEntry>>> getSubscriptionHistory();
}
