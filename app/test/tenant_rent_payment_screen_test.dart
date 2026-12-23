import 'package:app/dashboards/tenant/tenant_rent_payment_screen.dart';
import 'package:app/design_system/rently_theme.dart';
import 'package:app/services/monthly_billing_repository.dart';
import 'package:app/services/property_payment_details.dart';
import 'package:app/services/security_deposit_utr_ocr.dart';
import 'package:app/services/tenant_billing_repository.dart';
import 'package:app/services/tenant_payment_submission_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('opens proof upload when launched from a rejected rent card', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: TenantRentPaymentScreen(
          bill: const TenantRentBill(
            id: 'rent-charge-2026-12',
            billingMonth: '2026-12',
            lineItems: [
              BillingLineItem(type: 'rent', label: 'Rent', amount: 1200000),
            ],
            subtotal: 1200000,
            lateFineTotal: 0,
            adjustmentTotal: 0,
            total: 1200000,
            dueDate: '2026-12-10',
            status: 'due',
            propertyId: 'property-current',
          ),
          submissionService: _UnusedPaymentSubmissionService(),
          openProofUploadOnStart: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Payment proof'), findsOneWidget);
  });

  testWidgets('renders the Stitch palette and pinned proof action', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: RentlyTheme.light,
        home: TenantRentProofUploadScreen(
          bill: const TenantRentBill(
            id: 'rent-charge-2026-12',
            billingMonth: '2026-12',
            lineItems: [
              BillingLineItem(type: 'rent', label: 'Rent', amount: 1200000),
            ],
            subtotal: 1200000,
            lateFineTotal: 0,
            adjustmentTotal: 0,
            total: 1200000,
            dueDate: '2026-12-10',
            status: 'due',
            propertyId: 'property-current',
          ),
          paymentDetails: const PropertyPaymentDetails(
            upiId: 'landlord@upi',
            upiQrImageUrl: 'https://example.com/qr.png',
            upiDisplayName: 'Property Owner',
          ),
          service: _UnusedPaymentSubmissionService(),
          pickProof: () async => null,
          extractPaymentProof: (_) async => const PaymentProofOcrResult(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final summary = tester.widget<Container>(
      find.byKey(const Key('rent-proof-summary')),
    );
    final decoration = summary.decoration! as BoxDecoration;
    expect(decoration.color, RentlyPalette.warmSurface);
    expect(decoration.border?.top.color, RentlyPalette.border);
    expect(
      tester.widget<Text>(find.byKey(const Key('rent-proof-period'))).data,
      contains('2026'),
    );
    expect(find.text('₹12,000'), findsOneWidget);
    expect(find.text('Property Owner'), findsOneWidget);
    expect(find.text('landlord@upi'), findsOneWidget);
    expect(find.byKey(const Key('rent-proof-qr-image')), findsOneWidget);
    expect(find.byKey(const Key('rent-proof-submission-form')), findsOneWidget);
    expect(find.byKey(const Key('rent-payment-date')), findsOneWidget);
    expect(find.byKey(const Key('rent-utr-reference')), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pick-rent-payment-proof')), findsOneWidget);
    expect(find.byKey(const Key('submit-rent-payment-proof')), findsOneWidget);
  });
}

class _UnusedPaymentSubmissionService
    implements TenantPaymentSubmissionService {
  @override
  String get authenticatedTenantId => 'tenant-current';

  @override
  Stream<String?> get authenticatedUserChanges =>
      Stream<String?>.value('tenant-current');

  @override
  Stream<PropertyPaymentDetails?> watchPropertyPaymentDetails(
    String propertyId,
  ) => Stream<PropertyPaymentDetails?>.value(
    const PropertyPaymentDetails(
      upiId: 'landlord@upi',
      upiQrImageUrl: 'https://example.com/qr.png',
      upiDisplayName: 'Property Owner',
    ),
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
