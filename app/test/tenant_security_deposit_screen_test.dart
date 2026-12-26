import 'dart:typed_data';

import 'package:app/dashboards/tenant/tenant_security_deposit_screen.dart';
import 'package:app/design_system/rently_theme.dart';
import 'package:app/services/payment_app_launcher.dart';
import 'package:app/services/security_deposit_utr_ocr.dart';
import 'package:app/services/security_deposit_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'keeps the Stitch light palette when the device is in dark mode',
    (tester) async {
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await tester.pumpWidget(
        MaterialApp(
          theme: RentlyTheme.light,
          themeMode: ThemeMode.light,
          home: TenantSecurityDepositScreen(
            leaseId: 'lease-current',
            repository: _DepositRepository(),
            loadPropertyDetails: (_) async => {'upiId': 'landlord@upi'},
          ),
        ),
      );
      await tester.pumpAndSettle();

      final screenTheme = Theme.of(
        tester.element(
          find.byKey(const Key('tenant-security-deposit-summary')),
        ),
      );
      expect(screenTheme.brightness, Brightness.light);
      expect(screenTheme.scaffoldBackgroundColor, RentlyPalette.warmNeutral);
      expect(screenTheme.cardTheme.color, RentlyPalette.warmSurface);
      expect(
        screenTheme.inputDecorationTheme.fillColor,
        RentlyPalette.warmSurface,
      );
    },
  );

  testWidgets('reads and pre-fills the UTR from the selected screenshot', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    String? imagePathRead;
    await tester.pumpWidget(
      MaterialApp(
        home: TenantSecurityDepositScreen(
          leaseId: 'lease-current',
          repository: _DepositRepository(),
          pickProof: () async => PickedSecurityDepositProof(
            name: 'payment.png',
            bytes: Uint8List.fromList([1, 2, 3]),
            path: '/local/payment.png',
          ),
          extractPaymentProof: (path) async {
            imagePathRead = path;
            return const PaymentProofOcrResult(transactionRef: '123456789012');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    final picker = find.byKey(const Key('pick-deposit-proof'));
    await tester.ensureVisible(picker);
    await tester.pumpAndSettle();
    await tester.tap(picker);
    await tester.pumpAndSettle();

    expect(imagePathRead, '/local/payment.png');
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('deposit-utr-reference')))
          .controller
          ?.text,
      '123456789012',
    );
    expect(
      find.text('UTR detected. Check it before submitting.'),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const Key('deposit-utr-reference')),
      '123456789013',
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('deposit-utr-reference')))
          .controller
          ?.text,
      '123456789013',
    );
  });

  testWidgets('allows manual UTR entry when screenshot OCR finds nothing', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: TenantSecurityDepositScreen(
          leaseId: 'lease-current',
          repository: _DepositRepository(),
          pickProof: () async => PickedSecurityDepositProof(
            name: 'payment.png',
            bytes: Uint8List.fromList([1, 2, 3]),
            path: '/local/payment.png',
          ),
          extractPaymentProof: (_) async => const PaymentProofOcrResult(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final picker = find.byKey(const Key('pick-deposit-proof'));
    await tester.ensureVisible(picker);
    await tester.pumpAndSettle();
    await tester.tap(picker);
    await tester.pumpAndSettle();

    expect(
      find.text("We couldn't read the UTR, please enter it."),
      findsOneWidget,
    );
    final utrField = find.byKey(const Key('deposit-utr-reference'));
    await tester.enterText(utrField, '123456789012');
    expect(tester.widget<TextField>(utrField).controller?.text, '123456789012');
  });

  testWidgets('prefills the supplied outstanding balance in rupees', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: TenantSecurityDepositScreen(
          leaseId: 'lease-current',
          initialAmountPaise: 1234567,
          repository: _DepositRepository(),
          loadPropertyDetails: (_) async => {'upiId': 'landlord@upi'},
        ),
      ),
    );
    await tester.pumpAndSettle();

    final amountField = tester.widget<TextField>(
      find.byKey(const Key('deposit-installment-amount')),
    );
    expect(amountField.controller?.text, '12345.67');
  });

  testWidgets('shows a home action after the full deposit is confirmed', (
    tester,
  ) async {
    var returnedHome = false;
    await tester.pumpWidget(
      MaterialApp(
        home: TenantSecurityDepositScreen(
          leaseId: 'lease-current',
          repository: _DepositRepository(
            deposit: const SecurityDepositSummary(
              leaseId: 'lease-current',
              tenantId: 'tenant-current',
              landlordId: 'landlord-current',
              propertyId: 'property-current',
              unitId: 'unit-current',
              amountRequiredPaise: 1600000,
              amountVerifiedPaise: 1600000,
              status: 'received',
              pendingAttemptId: null,
              tenantName: 'Asha',
              propertyName: 'Current Property',
              roomNumber: 'Flat 12',
            ),
          ),
          loadPropertyDetails: (_) async => throw StateError(
            'Payment details should not load for a completed deposit.',
          ),
          onReturnHome: () => returnedHome = true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Security deposit fully received'), findsOneWidget);
    expect(find.byKey(const Key('deposit-payment-amount')), findsNothing);
    expect(find.byKey(const Key('deposit-payment-details')), findsNothing);
    expect(find.text('Enter a valid amount'), findsNothing);
    final homeButton = find.byKey(const Key('deposit-return-home'));
    expect(homeButton, findsOneWidget);
    await tester.tap(homeButton);

    expect(returnedHome, isTrue);
  });

  testWidgets(
    'opens proof selection when launched to re-upload deposit proof',
    (tester) async {
      var pickerCalls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: TenantSecurityDepositScreen(
            leaseId: 'lease-current',
            openProofUploadOnStart: true,
            repository: _DepositRepository(),
            pickProof: () async {
              pickerCalls++;
              return null;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(pickerCalls, 1);
      expect(find.byKey(const Key('pick-deposit-proof')), findsOneWidget);
    },
  );

  testWidgets('shows deposit payment details and opens an installed UPI app', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    String? copiedUpiId;
    String? launchedPackage;
    await tester.pumpWidget(
      MaterialApp(
        home: TenantSecurityDepositScreen(
          leaseId: 'lease-current',
          initialAmountPaise: 1234567,
          repository: _DepositRepository(),
          loadPropertyDetails: (_) async => {
            'upiId': 'landlord@upi',
            'upiQrImageUrl': 'https://example.com/property-qr.png',
            'upiDisplayName': 'Property Owner',
          },
          installedPaymentApps: () async => [_paymentApp],
          launchPaymentApp: (packageName) async {
            launchedPackage = packageName;
            return true;
          },
          copyUpiId: (upiId) async {
            copiedUpiId = upiId;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Current Property · Flat 12'), findsOneWidget);
    expect(find.text('AMOUNT TO PAY'), findsOneWidget);
    expect(find.text('Scan to pay with any UPI app'), findsOneWidget);
    expect(find.byKey(const Key('deposit-payment-details')), findsOneWidget);
    expect(find.text('Property Owner'), findsOneWidget);
    expect(find.text('landlord@upi'), findsOneWidget);
    expect(find.byKey(const Key('deposit-payment-qr-image')), findsOneWidget);
    expect(find.text('₹12,345.67'), findsOneWidget);
    final payButton = find.byKey(const Key('pay-deposit-with-upi'));
    expect(tester.widget<FilledButton>(payButton).onPressed, isNotNull);
    await tester.ensureVisible(payButton);
    await tester.pumpAndSettle();
    await tester.tap(payButton);
    await tester.pumpAndSettle();
    expect(find.text('Google Pay'), findsOneWidget);
    expect(find.byKey(const Key('payment-app-pay-later')), findsOneWidget);
    await tester.tap(find.byKey(Key('payment-app-${_paymentApp.packageName}')));
    await tester.pumpAndSettle();

    expect(copiedUpiId, 'landlord@upi');
    expect(launchedPackage, _paymentApp.packageName);
    expect(find.text('UPI ID copied'), findsOneWidget);
  });
}

const _paymentApp = PaymentApp(
  packageName: 'com.google.android.apps.nbu.paisa.user',
  name: 'Google Pay',
);

class _DepositRepository implements SecurityDepositRepository {
  _DepositRepository({this.deposit});

  final SecurityDepositSummary? deposit;

  @override
  String get authenticatedUid => 'tenant-current';

  @override
  Stream<String?> get authenticatedUserChanges =>
      Stream<String?>.value('tenant-current');

  @override
  Stream<SecurityDepositSummary?> watchDeposit(String leaseId) =>
      Stream<SecurityDepositSummary?>.value(
        deposit ??
            const SecurityDepositSummary(
              leaseId: 'lease-current',
              tenantId: 'tenant-current',
              landlordId: 'landlord-current',
              propertyId: 'property-current',
              unitId: 'unit-current',
              amountRequiredPaise: 1600000,
              amountVerifiedPaise: 365433,
              status: 'partially_received',
              pendingAttemptId: null,
              tenantName: 'Asha',
              propertyName: 'Current Property',
              roomNumber: 'Flat 12',
            ),
      ).asBroadcastStream();

  @override
  Stream<List<SecurityDepositAttempt>> watchTenantAttempts(String leaseId) =>
      Stream<List<SecurityDepositAttempt>>.value(const []).asBroadcastStream();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
