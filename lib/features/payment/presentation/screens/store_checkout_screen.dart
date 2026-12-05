import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../app/di/payment_service_provider.dart';
import '../../../../core/localization/app_localizations.dart';
import '../../../../core/responsive/responsive_extensions.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/app_screen_header.dart';
import '../../../subscription/domain/entities/subscription_plan.dart';
import '../../domain/services/payment_service.dart';
import '../providers/payment_provider.dart';
import '../widgets/order_summary_card.dart';
import '../widgets/store_buy_button.dart';
import 'payment_success_screen.dart';

/// Checkout step for a chosen [SubscriptionPlan]: a single "Subscribe via
/// App Store / Google Play" action plus "Restore Purchases". The store
/// (and therefore the copy and icon) follows the bound [PaymentService] —
/// there is no other way to pay inside the app.
class StoreCheckoutScreen extends ConsumerWidget {
  const StoreCheckoutScreen({super.key, required this.plan});

  final SubscriptionPlan plan;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen<PaymentState>(paymentControllerProvider, (previous, next) {
      if (next.isSuccess) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute<void>(
            builder: (_) =>
                PaymentSuccessScreen(activationPending: next.activationPending),
          ),
        );
      } else if (next.isFailure) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(next.errorMessage ?? context.t('error.unknown')),
            ),
          );
        ref.read(paymentControllerProvider.notifier).dismissError();
      }
    });

    final copy = StoreCopy.of(ref.watch(paymentServiceProvider).provider);

    return Scaffold(
      backgroundColor: context.appBackground,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: context.isTablet || context.isDesktop
                  ? 520
                  : double.infinity,
            ),
            child: Column(
              children: [
                AppScreenHeader(title: context.t(copy.titleKey)),
                Expanded(
                  child: _CheckoutBody(plan: plan, copy: copy),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CheckoutBody extends ConsumerWidget {
  const _CheckoutBody({required this.plan, required this.copy});

  final SubscriptionPlan plan;
  final StoreCopy copy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final paymentState = ref.watch(paymentControllerProvider);
    final controller = ref.read(paymentControllerProvider.notifier);
    final secondaryStyle = TextStyle(
      fontFamily: 'Almarai',
      fontSize: context.sp(13),
      color: context.appTextSecondary,
    );

    return ListView(
      padding: EdgeInsets.fromLTRB(
        context.sp(20),
        context.sp(4),
        context.sp(20),
        context.sp(28),
      ),
      children: [
        OrderSummaryCard(
          planTitle: plan.title,
          periodSuffix: plan.periodSuffix,
          price: plan.displayPrice,
        ),
        SizedBox(height: context.sp(24)),
        StoreBuyButton(
          label: context.t(copy.buyButtonKey),
          icon: copy.icon,
          isBusy: paymentState.isBusy,
          onPressed: () => controller.purchaseViaStore(plan: plan),
        ),
        SizedBox(height: context.sp(16)),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.lock_outline_rounded,
              size: context.sp(14),
              color: context.appTextSecondary,
            ),
            SizedBox(width: context.sp(6)),
            Flexible(
              child: Text(
                context.t(copy.secureNoteKey),
                style: secondaryStyle.copyWith(fontSize: context.sp(12)),
              ),
            ),
          ],
        ),
        if (paymentState.isActivating) ...[
          SizedBox(height: context.sp(12)),
          Text(
            context.t('payment.activating'),
            textAlign: TextAlign.center,
            style: secondaryStyle,
          ),
        ],
        SizedBox(height: context.sp(20)),
        Center(
          child: TextButton(
            onPressed: paymentState.isBusy ? null : controller.restorePurchases,
            child: Text(
              context.t('iap.restore_button'),
              style: secondaryStyle.copyWith(
                fontWeight: FontWeight.w700,
                color: context.appPrimary,
                decoration: TextDecoration.underline,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Store-specific checkout copy and icon.
class StoreCopy {
  const StoreCopy._({
    required this.titleKey,
    required this.buyButtonKey,
    required this.secureNoteKey,
    required this.icon,
  });

  factory StoreCopy.of(PaymentProviderKind provider) => switch (provider) {
    PaymentProviderKind.appleInAppPurchase => const StoreCopy._(
      titleKey: 'iap.title',
      buyButtonKey: 'iap.buy_button',
      secureNoteKey: 'iap.secure_note',
      icon: Icons.apple,
    ),
    PaymentProviderKind.googlePlayBilling => const StoreCopy._(
      titleKey: 'iap.google.title',
      buyButtonKey: 'iap.google.buy_button',
      secureNoteKey: 'iap.google.secure_note',
      icon: Icons.shop,
    ),
  };

  final String titleKey;
  final String buyButtonKey;
  final String secureNoteKey;
  final IconData icon;
}
