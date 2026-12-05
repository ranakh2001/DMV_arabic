/// Maps a backend [SubscriptionPackage]'s duration to the fixed store
/// product IDs. The same IDs are registered in **both** App Store Connect
/// (Non-Renewing Subscriptions) and Google Play Console (one-time
/// consumable in-app products), so one table serves both stores.
///
/// The backend package catalogue has no populated field that maps 1:1 to a
/// store product ID (`apple_product_id` is null), so this matches by exact
/// duration.
class StoreProductCatalog {
  StoreProductCatalog._();

  static const String monthly = 'com.dmv.us.monthly';
  static const String sixMonths = 'com.dmv.us.sixmonths';

  static const Set<String> productIds = {monthly, sixMonths};

  static const int monthlyDays = 30;
  static const int sixMonthsDays = 180;

  /// Null for any duration that has no store product, so such a package is
  /// never sold (rather than silently charged as another product).
  static String? productIdForDurationDays(int days) => switch (days) {
    monthlyDays => monthly,
    sixMonthsDays => sixMonths,
    _ => null,
  };
}
