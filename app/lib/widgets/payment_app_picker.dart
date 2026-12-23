import 'package:flutter/material.dart';

import '../services/payment_app_launcher.dart';

Future<PaymentApp?> showPaymentAppPicker(
  BuildContext context, {
  required List<PaymentApp> apps,
}) {
  return showModalBottomSheet<PaymentApp>(
    context: context,
    builder: (context) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          const ListTile(
            title: Text('Open payment app'),
            subtitle: Text(
              'The UPI ID is copied. Paste it in the app and enter the amount '
              'shown on this screen.',
            ),
          ),
          for (final app in apps)
            ListTile(
              key: Key('payment-app-${app.packageName}'),
              leading: const Icon(Icons.account_balance_wallet_outlined),
              title: Text(app.name),
              onTap: () => Navigator.pop(context, app),
            ),
          const Divider(height: 1),
          ListTile(
            key: const Key('payment-app-pay-later'),
            leading: const Icon(Icons.schedule_outlined),
            title: const Text("Pay later / I'll use another app"),
            onTap: () => Navigator.pop(context),
          ),
        ],
      ),
    ),
  );
}
