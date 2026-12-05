import 'package:dmv/features/payment/presentation/widgets/store_buy_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../../helpers/test_app.dart';

void main() {
  Future<void> pump(
    WidgetTester tester, {
    bool isBusy = false,
    VoidCallback? onPressed,
  }) => tester.pumpWidget(
    testApp(
      Scaffold(
        body: StoreBuyButton(
          label: 'اشترك عبر Google Play',
          icon: Icons.shop,
          isBusy: isBusy,
          onPressed: onPressed ?? () {},
        ),
      ),
    ),
  );

  testWidgets('renders label and icon (RTL)', (tester) async {
    await pump(tester);

    expect(find.text('اشترك عبر Google Play'), findsOneWidget);
    expect(find.byIcon(Icons.shop), findsOneWidget);
    expect(
      Directionality.of(tester.element(find.byType(StoreBuyButton))),
      TextDirection.rtl,
    );
  });

  testWidgets('calls onPressed when tapped', (tester) async {
    var taps = 0;
    await pump(tester, onPressed: () => taps++);

    await tester.tap(find.byType(StoreBuyButton));
    expect(taps, 1);
  });

  testWidgets('busy: shows a spinner instead of the label and ignores taps', (
    tester,
  ) async {
    var taps = 0;
    await pump(tester, isBusy: true, onPressed: () => taps++);

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('اشترك عبر Google Play'), findsNothing);
    await tester.tap(find.byType(StoreBuyButton));
    expect(taps, 0);
  });
}
