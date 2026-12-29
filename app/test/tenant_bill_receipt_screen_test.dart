import 'dart:typed_data';

import 'package:app/dashboards/tenant/tenant_bill_receipt_screen.dart';
import 'package:app/services/monthly_billing_repository.dart';
import 'package:app/services/tenant_billing_repository.dart';
import 'package:app/services/tenant_payment_history_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('receipt shows recorded payment data and breakdown', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: TenantBillReceiptScreen(
          payment: _verifiedPayment(),
          bill: _bill(),
          propertyName: 'Maple House',
          unitLabel: 'Unit 4',
          address: 'Indiranagar, Bengaluru, Karnataka',
          tenantName: 'Ada Tenant',
          landlordName: 'Morgan Landlord',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Bill Receipt'), findsOneWidget);
    expect(find.text('OFFICIAL RECEIPT'), findsOneWidget);
    expect(find.text('₹20,000.00'), findsNWidgets(2));
    expect(find.text('Maple House · Unit 4'), findsOneWidget);
    expect(find.text('Indiranagar, Bengaluru, Karnataka'), findsOneWidget);
    expect(find.text('Ada Tenant'), findsOneWidget);
    expect(find.text('Morgan Landlord'), findsNWidgets(2));
    expect(find.text('Electricity'), findsOneWidget);
    expect(find.text('UPI transfer'), findsOneWidget);
    expect(find.text('123456789012'), findsOneWidget);
    expect(find.text('Payment date'), findsOneWidget);
    expect(find.textContaining('Paid in full'), findsOneWidget);
    expect(find.text('Due date'), findsNothing);
  });

  testWidgets('share and download actions generate a PDF', (tester) async {
    Uint8List? sharedBytes;
    Uint8List? savedBytes;
    String? sharedName;
    String? savedName;
    await tester.pumpWidget(
      MaterialApp(
        home: TenantBillReceiptScreen(
          payment: _verifiedPayment(),
          bill: _bill(),
          propertyName: 'Maple House',
          unitLabel: 'Unit 4',
          tenantName: 'Ada Tenant',
          landlordName: 'Morgan Landlord',
          onSharePdf: (bytes, name) async {
            sharedBytes = bytes;
            sharedName = name;
          },
          onSavePdf: (bytes, name) async {
            savedBytes = bytes;
            savedName = name;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('tenant-bill-receipt-share')));
    await tester.pumpAndSettle();
    expect(sharedBytes, isNotNull);
    expect(String.fromCharCodes(sharedBytes!.take(4)), '%PDF');
    expect(sharedName, 'rently-receipt-2026-12-payment-verified');

    await tester.tap(find.byKey(const Key('tenant-bill-receipt-download')));
    await tester.pumpAndSettle();
    expect(savedBytes, isNotNull);
    expect(String.fromCharCodes(savedBytes!.take(4)), '%PDF');
    expect(savedName, 'rently-receipt-2026-12-payment-verified');
  });

  testWidgets('receipt lets the tenant view submitted payment proof', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: TenantBillReceiptScreen(
          payment: _verifiedPayment(
            proofUrl:
                'https://res.cloudinary.com/rently/image/upload/proof.jpg',
          ),
          propertyName: 'Maple House',
          unitLabel: 'Unit 4',
          tenantName: 'Ada Tenant',
          landlordName: 'Morgan Landlord',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Payment Proof'), findsOneWidget);
    expect(
      find.byKey(const Key('tenant-bill-receipt-view-proof')),
      findsOneWidget,
    );

    final viewProofButton = find.byKey(
      const Key('tenant-bill-receipt-view-proof'),
    );
    await tester.ensureVisible(viewProofButton);
    await tester.tap(viewProofButton);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const Key('tenant-bill-receipt-proof-dialog')),
      findsOneWidget,
    );
    expect(find.text('Submitted payment proof'), findsOneWidget);
    expect(
      find.byKey(const Key('tenant-bill-receipt-proof-full-image')),
      findsOneWidget,
    );
  });
}

TenantPaymentHistoryEntry _verifiedPayment({String? proofUrl}) =>
    TenantPaymentHistoryEntry(
      paymentId: 'payment-verified',
      rentChargeId: 'charge-2026-12',
      billingMonth: '2026-12',
      amountPaise: 2000000,
      status: 'verified',
      submittedAt: DateTime(2026, 12, 4),
      paymentDate: '2026-12-04',
      reviewedAt: DateTime(2026, 12, 5),
      transactionRef: '123456789012',
      method: 'upi_qr',
      proofUrl: proofUrl,
    );

TenantRentBill _bill() => TenantRentBill(
  id: 'charge-2026-12',
  billingMonth: '2026-12',
  lineItems: const [
    BillingLineItem(type: 'rent', label: 'Rent', amount: 1800000),
    BillingLineItem(type: 'electricity', label: 'Electricity', amount: 200000),
  ],
  subtotal: 2000000,
  lateFineTotal: 0,
  adjustmentTotal: 0,
  total: 2000000,
  dueDate: '2026-12-25',
  status: 'paid',
);
