# Google Play Billing — backend (Laravel) requirements

Written for the backend engineer maintaining `https://usaarabdrivers.com/api`.

> **ملخص بالعربي:** Google Play رفض التطبيق لأنه كان يستخدم Stripe لبيع
> الاشتراكات على أندرويد (Payments policy). تطبيق Flutter الآن يبيع
> الاشتراكات على أندرويد **فقط** عبر Google Play Billing، وتم حذف Stripe
> بالكامل من التطبيق. المطلوب من الباك اند: endpoint جديد
> `POST /subscriptions/google-play`، ودعم `platform: "android"` في
> `POST /subscriptions/verify`، والتحقق من الشراء عبر Google Play Developer
> API، ثم تفعيل الاشتراك بنفس منطق تفعيل Apple/Stripe الحالي.

## 1. What the Android client does now

Stripe is gone from the Android app (no `/subscriptions/initiate`, no
PaymentIntent, no card form, no Google Pay). Android now uses exactly the
same flow as iOS, with Google Play instead of the App Store:

| Step | Method | Endpoint | Payload / notes |
|---|---|---|---|
| 1 | GET | `/subscriptions/apple-account-token` | Same endpoint as iOS → `{ token }` (UUID). Android passes it to Play as `obfuscatedAccountId`. |
| 2 | — | Google Play purchase of `com.dmv.us.monthly` / `com.dmv.us.sixmonths` (one-time in-app products) | |
| 3 | POST | `/subscriptions/verify` | `{ transaction_id, product_id, receipt_data, purchase_token, platform: "android" }` — verification only, must **not** activate |
| 4 | POST | `/subscriptions/google-play` | **new** — `{ transaction_id, product_id, purchase_token }` — **activates** the subscription |
| 5 | — | Client **consumes** the purchase in Play (so the product can be bought again next period) | |
| 6 | GET | `/subscriptions/status` | polled 3× (1 s apart), unchanged |

Field meanings on Android:

* `purchase_token` — the Play purchase token (`Purchase.getPurchaseToken()`).
  `receipt_data` carries the same value (kept for symmetry with iOS).
  **This is the unique key of a Google Play purchase.**
* `transaction_id` — the Play order ID (`GPA.xxxx-xxxx-xxxx-xxxxx`). Play
  omits it for some purchases (e.g. promo codes); then the client sends the
  purchase token here as well.
* `product_id` — `com.dmv.us.monthly` or `com.dmv.us.sixmonths`.

Retry semantics (same as iOS):

* The client consumes the purchase only after step 4 returns
  `success: true`.
* On a network error / 5xx in step 3 or 4 nothing is consumed; on the next
  app launch the client asks Play for owned purchases and **repeats steps 3
  and 4** for each. Both endpoints must therefore be **idempotent on
  `purchase_token`**.
* On a **4xx** the client gives up on that purchase and leaves it
  unacknowledged, so Google refunds the user automatically after 3 days.
  Only return 4xx for a definitive rejection (fake / foreign / revoked
  purchase), never for a temporary problem.

iOS requests are unchanged (`platform: "ios"`, `/subscriptions/apple-iap`).

## 2. Google Play Console setup (whoever owns the console)

1. **Monetize → Products → In-app products**: create two *one-time*
   products, active, priced:
   * `com.dmv.us.monthly` — 30-day package
   * `com.dmv.us.sixmonths` — 180-day package

   The IDs must match exactly (they're shared with App Store Connect).
   Do **not** create them as Play "Subscriptions"; the app sells fixed
   periods the backend tracks, like the iOS Non-Renewing Subscriptions.
2. **Setup → API access** (or Google Cloud Console): create a service
   account, enable *Google Play Android Developer API*, download its JSON
   key. In Play Console → *Users and permissions*, invite the service
   account with **View financial data** and **Manage orders and
   subscriptions** for this app. (Permissions can take up to 24 h to
   propagate.)
3. **Setup → License testing**: add tester Gmail accounts so test purchases
   are free.
4. (Optional, recommended) **Monetize → Monetization setup → Real-time
   developer notifications**: a Pub/Sub topic pushing to
   `POST /webhooks/google-play` (see §5).

## 3. Endpoints

### `POST /subscriptions/verify` — add the `platform: "android"` branch

Validate: `transaction_id` (string), `product_id` (in the two IDs),
`purchase_token` (string, required if android), `platform` (in: ios,android).

For Android, call the Google Play Developer API:

```
GET https://androidpublisher.googleapis.com/androidpublisher/v3/applications/{packageName}/purchases/products/{productId}/tokens/{purchaseToken}
```

Return `{ success: true }` only if **all** hold:

* the call succeeds (404 / 400 → 422 "تعذر التحقق من عملية الشراء.")
* `purchaseState == 0` (purchased; `1` canceled, `2` pending → 422)
* `orderId == transaction_id`, **or** `transaction_id == purchase_token`
  (no order ID)
* if `obfuscatedExternalAccountId` is set, it equals the authenticated
  user's account token (else **409** "هذه العملية مرتبطة بحساب آخر.")
* the purchase token is not already recorded for **another** user (409)
* optionally reject `purchaseType == 0` (license-test purchase) in
  production unless the user is a known tester

Then upsert a `google_play_verified_purchases` row (token, user, product,
order id, purchase time). **Do not activate here.** If the token is already
recorded for this same user, return 200 (idempotent replay). Note that a
replayed purchase may already be consumed (`consumptionState == 1`) — that
is fine for a replay.

### `POST /subscriptions/google-play` — **new**, activates

Validate: `transaction_id`, `product_id`, `purchase_token`.

Inside a DB transaction, with a row lock on the token:

1. If a `payments` row with `provider = google_play` and this
   `purchase_token` exists → same user: 200 `{ success: true }`; other
   user: 409.
2. Require a `google_play_verified_purchases` row for this token and user
   (`/verify` must run first) → otherwise 422.
3. Map the **stored** product ID (not the request's) to the package (§4).
4. Create the `payments` row (`provider = google_play`,
   `provider_transaction_id = order id or token`, `purchase_token`,
   `payment_status = paid`, `platform = android`, amount from the package).
5. Call the same `SubscriptionActivator` the Stripe webhook / Apple path
   uses (extend/create the subscription by `duration_days`).
6. **Acknowledge** the purchase server-side as a safety net:
   `POST .../purchases/products/{productId}/tokens/{token}:acknowledge`.
   Play auto-refunds purchases that stay unacknowledged for 3 days; the
   client consumes it right after this call, but if the app is killed
   first, the server acknowledgement still protects the sale. Ignore the
   "already acknowledged / consumed" error. Do **not** consume server-side
   (the client does it).

### `GET /subscriptions/apple-account-token`

Already exists for iOS; Android now calls it too. Return the same per-user
UUID. (Optional: rename the column to `store_account_token` later — keep the
route path, old app builds use it.)

### `POST /subscriptions/initiate` (Stripe)

The new Android build never calls it. Once the new version is live and
most users have updated, reject `platform: "android"` (and `"ios"`) with
422, so no app build can start a Stripe payment anymore. If the website
still sells via Stripe, keep the web path.

## 4. Product → package mapping

Must mirror the app's `StoreProductCatalog`:

| Store product ID (App Store + Google Play) | Package | Duration |
|---|---|---|
| `com.dmv.us.monthly` | monthly package | 30 days |
| `com.dmv.us.sixmonths` | 6-month package | 180 days |

The app only lists packages whose duration is exactly 30 or 180 days and
whose product exists in the store, priced by the store (not by
`price_usd`).

## 5. Refunds (optional, recommended)

With RTDN enabled, Google posts a Pub/Sub message containing
`voidedPurchaseNotification { purchaseToken, orderId, productType,
refundType }` when a purchase is refunded / charged back. Mark the payment
refunded and expire the subscription it activated. Alternatively, poll the
**Voided Purchases API** daily:
`GET .../applications/{packageName}/purchases/voidedpurchases`.

## 6. Laravel stub

```bash
composer require google/apiclient
```

```php
// config/services.php
'google_play' => [
    'package_name'         => env('GOOGLE_PLAY_PACKAGE_NAME', 'dmv.arabic.us'),
    'service_account_json' => env('GOOGLE_PLAY_SERVICE_ACCOUNT_JSON'), // path to the JSON key
    'allow_test_purchases' => env('GOOGLE_PLAY_ALLOW_TEST_PURCHASES', false),
],
```

```php
// routes/api.php (inside the auth:sanctum group)
Route::post('subscriptions/google-play', [GooglePlayController::class, 'record']);
// subscriptions/verify: branch on $request->platform === 'android'
// unauthenticated (Pub/Sub push, verify the JWT / shared secret):
Route::post('webhooks/google-play', [GooglePlayNotificationsController::class, 'handle']);
```

```php
// app/Services/GooglePlayVerifier.php
use Google\Client;
use Google\Service\AndroidPublisher;
use Google\Service\AndroidPublisher\ProductPurchasesAcknowledgeRequest;

final class GooglePlayVerifier
{
    private AndroidPublisher $publisher;

    public function __construct()
    {
        $client = new Client();
        $client->setAuthConfig(config('services.google_play.service_account_json'));
        $client->addScope(AndroidPublisher::ANDROIDPUBLISHER);
        $this->publisher = new AndroidPublisher($client);
    }

    /** @return \Google\Service\AndroidPublisher\ProductPurchase|null */
    public function fetch(string $productId, string $token)
    {
        try {
            return $this->publisher->purchases_products->get(
                config('services.google_play.package_name'), $productId, $token,
            );
        } catch (\Google\Service\Exception $e) {
            if (in_array($e->getCode(), [400, 404, 410], true)) return null; // not a real purchase
            throw $e;                                                       // 5xx → retryable
        }
    }

    public function acknowledge(string $productId, string $token): void
    {
        try {
            $this->publisher->purchases_products->acknowledge(
                config('services.google_play.package_name'), $productId, $token,
                new ProductPurchasesAcknowledgeRequest(),
            );
        } catch (\Google\Service\Exception $e) {
            // Already acknowledged / consumed by the client — fine.
        }
    }
}
```

```php
// verify(), android branch
$p = $this->googlePlay->fetch($request->product_id, $request->purchase_token);
$fail = fn ($msg = 'تعذر التحقق من عملية الشراء.', $code = 422) =>
    response()->json(['success' => false, 'message' => $msg], $code);

if ($p === null || $p->getPurchaseState() !== 0)                 return $fail();
$orderOk = $p->getOrderId() === $request->transaction_id
        || $request->transaction_id === $request->purchase_token;
if (! $orderOk)                                                  return $fail();
if ($p->getObfuscatedExternalAccountId()
    && $p->getObfuscatedExternalAccountId() !== $user->apple_account_token)
                                                                 return $fail('هذه العملية مرتبطة بحساب آخر.', 409);
if ($p->getPurchaseType() === 0 && ! config('services.google_play.allow_test_purchases'))
                                                                 return $fail();

$existing = GooglePlayVerifiedPurchase::where('purchase_token', $request->purchase_token)->first();
if ($existing && $existing->user_id !== $user->id)               return $fail('هذه العملية مرتبطة بحساب آخر.', 409);

GooglePlayVerifiedPurchase::updateOrCreate(
    ['purchase_token' => $request->purchase_token],
    ['user_id' => $user->id, 'product_id' => $request->product_id,
     'order_id' => $p->getOrderId(),
     'purchased_at' => Carbon::createFromTimestampMs($p->getPurchaseTimeMillis())],
);
return response()->json(['success' => true]);
```

```php
// app/Http/Controllers/Api/GooglePlayController.php
public function record(RecordGooglePlayPurchaseRequest $request): JsonResponse
{
    $user = $request->user();

    $response = DB::transaction(function () use ($user, $request) {
        $existing = Payment::where('provider', 'google_play')
            ->where('purchase_token', $request->purchase_token)
            ->lockForUpdate()->first();
        if ($existing) {
            return $existing->user_id === $user->id
                ? response()->json(['success' => true])
                : response()->json(['success' => false, 'message' => 'هذه العملية مرتبطة بحساب آخر.'], 409);
        }

        $verified = GooglePlayVerifiedPurchase::where('purchase_token', $request->purchase_token)
            ->where('user_id', $user->id)->first();
        if (! $verified) {
            return response()->json(['success' => false, 'message' => 'تعذر التحقق من عملية الشراء.'], 422);
        }

        $package = SubscriptionPackage::forStoreProduct($verified->product_id); // §4

        $payment = Payment::create([
            'user_id'                 => $user->id,
            'subscription_package_id' => $package->id,
            'provider'                => 'google_play',
            'provider_transaction_id' => $verified->order_id ?? $verified->purchase_token,
            'purchase_token'          => $verified->purchase_token,
            'amount_usd'              => $package->price_usd,
            'payment_status'          => 'paid',
            'platform'                => 'android',
        ]);

        $this->activator->activate($user, $package, $payment); // same as Stripe / Apple

        return response()->json(['success' => true]);
    });

    if ($response->getStatusCode() === 200) {
        $this->googlePlay->acknowledge($request->product_id, $request->purchase_token);
    }
    return $response;
}
```

```php
// migration
Schema::table('payments', function (Blueprint $t) {
    // provider already added for Apple ('stripe' | 'apple_iap') — now also 'google_play'
    $t->string('purchase_token', 512)->nullable()->after('provider_transaction_id');
    $t->unique(['provider', 'purchase_token']);
});
Schema::create('google_play_verified_purchases', function (Blueprint $t) {
    $t->id();
    $t->string('purchase_token', 512)->unique();
    $t->foreignId('user_id')->constrained();
    $t->string('product_id', 64);
    $t->string('order_id', 64)->nullable();
    $t->timestamp('purchased_at');
    $t->timestamps();
});
```

(If the DB rejects a unique index on a 512-char column, store and index a
`sha256` of the token instead.)

## 7. Response envelope

Unchanged: `{ success: bool, message?: string, data?: object }`. The app
shows `message` (Arabic) directly in a snackbar on failure.

## 8. Test plan

* License tester buys `com.dmv.us.monthly` → `/verify` 200 →
  `/google-play` 200 → `/subscriptions/status` active.
* Replay `/google-play` with the same `purchase_token` → 200, no second
  subscription.
* `/google-play` with a token that never went through `/verify` → 422.
* `/verify` with a random token → 422; with a token bought by another
  account → 409.
* Kill the app right after paying → reopen → purchase is recorded on
  launch (steps 3–4 replayed) and the subscription becomes active.
* Buy monthly, let the backend expire it, buy monthly again → works (the
  client consumed the first purchase).

## 9. Resubmitting to Google Play

1. Upload the new AAB with a higher `versionCode` (pubspec `version: x.y.z+N`).
2. **Policy → App content → Data safety**: if "Financial info / payment
   info" was declared because of Stripe, update it (purchases are now
   handled by Google Play).
3. **Policy status** → the Payments violation → *Send changes for review*.
