import 'dart:async';
import 'dart:io';
import 'package:dmv/firebase_options.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'app/app.dart';
import 'app/bootstrap.dart';
import 'app/di/payment_service_provider.dart';
import 'core/payment/in_app_purchase_bootstrap.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Subscriptions are sold only through the platform store: Apple In-App
  // Purchase on iOS, Google Play Billing on Android.
  await initializeInAppPurchase();

  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  final container = await bootstrap();

  // Subscribe to the store's purchase stream before the first frame, so
  // transactions interrupted in a previous session are verified and
  // recorded even if the paywall is never opened. StoreKit redelivers those
  // by itself; Google Play only does so when asked.
  final paymentService = container.read(paymentServiceProvider);
  if (Platform.isAndroid) {
    unawaited(paymentService.resumeInterruptedPurchases());
  }

  runApp(UncontrolledProviderScope(container: container, child: const App()));
}
