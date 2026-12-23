import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class PaymentApp {
  const PaymentApp({required this.packageName, required this.name});

  final String packageName;
  final String name;
}

typedef InstalledPaymentAppsLoader = Future<List<PaymentApp>> Function();
typedef PaymentAppOpener = Future<bool> Function(String packageName);
typedef PaymentIdCopier = Future<void> Function(String upiId);

class PaymentAppLauncher {
  static const _channel = MethodChannel('com.rently/payment_apps');

  static Future<void> copyUpiId(String upiId) async {
    await Clipboard.setData(ClipboardData(text: upiId));
  }

  static Future<List<PaymentApp>> getInstalledApps() async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return const [];
    }

    final apps =
        await _channel.invokeListMethod<dynamic>('getInstalledPaymentApps') ??
        const [];
    return apps
        .map((app) {
          final values = Map<Object?, Object?>.from(app as Map);
          return PaymentApp(
            packageName: values['packageName'] as String,
            name: values['name'] as String,
          );
        })
        .toList(growable: false);
  }

  static Future<bool> openApp(String packageName) async {
    if (defaultTargetPlatform != TargetPlatform.android) return false;
    return await _channel.invokeMethod<bool>('openPaymentApp', {
          'packageName': packageName,
        }) ??
        false;
  }
}
