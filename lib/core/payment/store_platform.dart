/// The app store that sells subscriptions on the current device. Apps
/// distributed through the App Store / Google Play must sell digital
/// content through that store's own billing (App Store Guideline 3.1.1,
/// Google Play Payments policy), so this is also the *only* payment rail.
enum StorePlatform {
  /// Apple In-App Purchase (StoreKit) — iOS.
  appStore('ios'),

  /// Google Play Billing — Android.
  googlePlay('android');

  const StorePlatform(this.apiValue);

  /// Value sent as `platform` to the backend.
  final String apiValue;
}
