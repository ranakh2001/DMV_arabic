import 'package:flutter/foundation.dart' show debugPrint;
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import '../../../../core/errors/failure.dart';
import '../../../../core/localization/strings_ar.dart' show stringsAr;
import '../../../../core/localization/strings_en.dart' show stringsEn;
import '../../../../core/payment/apple_iap_diagnostics.dart';
import '../../../../core/payment/store_product_catalog.dart';
import '../../../../core/utils/result.dart';
import '../../../subscription/domain/entities/subscription_package.dart';
import '../../../subscription/domain/repositories/subscription_repository.dart';

/// Joins the backend package catalogue with the store's product details
/// (App Store or Google Play — whichever [InAppPurchase] talks to on this
/// device).
class StoreCatalogue {
  const StoreCatalogue({
    required InAppPurchase store,
    required SubscriptionRepository subscriptionRepository,
  }) : _store = store,
       _subscriptionRepository = subscriptionRepository;

  final InAppPurchase _store;
  final SubscriptionRepository _subscriptionRepository;

  /// Backend catalogue narrowed to packages whose mapped store product
  /// exists, each carrying the store's own title and localized price.
  ///
  /// If the store is unreachable or none of our products are found, this is
  /// a failure with a user-facing message — never the backend's USD prices,
  /// which could differ from what the store would charge.
  Future<Result<List<SubscriptionPackage>>> availablePlans() async {
    final result = await _subscriptionRepository.getSubscriptionPackages();
    final packages = result.valueOrNull;
    if (packages == null) return result;

    try {
      if (!await _store.isAvailable()) {
        return _failure('store_unavailable', 'iap.error.unavailable');
      }
      final response = await _store.queryProductDetails(
        StoreProductCatalog.productIds,
      );
      if (response.notFoundIDs.isNotEmpty) {
        logIapStage('products_not_found_in_store', error: response.notFoundIDs);
      }
      if (response.error != null) {
        return _failure(
          'query_product_details_error',
          'iap.error.product_not_found',
          error: '${response.error!.code}: ${response.error!.message}',
        );
      }

      final available = _match(packages, response.productDetails);
      if (available.isEmpty) {
        return _failure(
          'no_purchasable_packages',
          'iap.error.product_not_found',
        );
      }
      return Result.success(available);
    } catch (e, st) {
      debugPrint('[IAP] getAvailablePlans failed: $e\n$st');
      return _failure(
        'get_available_plans_exception',
        'iap.error.unavailable',
        error: e,
      );
    }
  }

  List<SubscriptionPackage> _match(
    List<SubscriptionPackage> packages,
    List<ProductDetails> products,
  ) {
    final details = {for (final p in products) p.id: p};
    final available = <SubscriptionPackage>[];
    for (final package in packages) {
      final productId = StoreProductCatalog.productIdForDurationDays(
        package.durationDays,
      );
      if (productId == null) {
        logIapStage(
          'package_duration_unmapped',
          error: '${package.id}: ${package.durationDays} days',
        );
        continue;
      }
      final product = details[productId];
      if (product == null) continue;
      available.add(
        package.withStoreDetails(
          title: _displayTitle(product),
          price: product.price,
        ),
      );
    }
    return available;
  }

  /// Google Play's `title` carries the app name ("Monthly (DMV بالعربي)");
  /// its `name` is the bare product name the plan card wants.
  static String _displayTitle(ProductDetails product) =>
      product is GooglePlayProductDetails
      ? product.productDetails.name
      : product.title;

  Result<List<SubscriptionPackage>> _failure(
    String stage,
    String key, {
    Object? error,
  }) => Result.failure(
    UnavailableFailure(
      messageAr: iapUserMessage(stage, stringsAr[key]!, error: error),
      messageEn: stringsEn[key],
    ),
  );
}
