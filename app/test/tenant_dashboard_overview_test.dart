import 'package:app/dashboards/tenant_dashboard_screen.dart';
import 'package:app/services/monthly_billing_repository.dart';
import 'package:app/services/security_deposit_repository.dart';
import 'package:app/services/tenant_billing_repository.dart';
import 'package:app/services/tenant_payment_history_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('shows outstanding deposit and opens payment with its balance', (
    tester,
  ) async {
    int? submittedAmountPaise;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TenantDashboardOverview(
            tenantId: 'tenant-current',
            tenantName: 'Asha',
            propertyName: 'Current Property',
            propertyAddress: '',
            roomNumber: 'Flat 12',
            joiningDate: '2026-01-15',
            rentDueDay: 15,
            currentBill: null,
            payments: const [],
            leasesStream: Stream.value(const <Map<String, dynamic>>[]),
            securityDeposit: _deposit(),
            onRefresh: () async {},
            onRetryBills: () {},
            onRetryPayments: () {},
            onOpenBill: (_) {},
            onOpenPaymentHistory: () {},
            onOpenSecurityDeposit: () {},
            onPaySecurityDeposit: (amountPaise) {
              submittedAmountPaise = amountPaise;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const Key('tenant-dashboard-security-deposit-card')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(
              const Key('tenant-dashboard-security-deposit-outstanding'),
            ),
          )
          .data,
      '₹11,000',
    );
    expect(
      find.text('Joined 15 Jan 2026 · Monthly due day: 15th'),
      findsOneWidget,
    );

    await tester.ensureVisible(
      find.byKey(const Key('tenant-dashboard-pay-security-deposit')),
    );
    await tester.tap(
      find.byKey(const Key('tenant-dashboard-pay-security-deposit')),
    );
    expect(submittedAmountPaise, 1100000);
  });

  testWidgets('does not offer deposit payment while an attempt is pending', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TenantDashboardOverview(
            tenantId: 'tenant-current',
            tenantName: 'Asha',
            propertyName: 'Current Property',
            propertyAddress: '',
            roomNumber: 'Flat 12',
            currentBill: null,
            payments: const [],
            leasesStream: Stream.value(const <Map<String, dynamic>>[]),
            securityDeposit: _deposit(
              status: 'pending_verification',
              pendingAttemptId: 'attempt-current',
            ),
            onRefresh: () async {},
            onRetryBills: () {},
            onRetryPayments: () {},
            onOpenBill: (_) {},
            onOpenPaymentHistory: () {},
            onOpenSecurityDeposit: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Awaiting landlord verification'), findsOneWidget);
    expect(
      find.byKey(const Key('tenant-dashboard-pay-security-deposit')),
      findsNothing,
    );
  });

  testWidgets('shows rejected deposit reason and separate recovery actions', (
    tester,
  ) async {
    var reuploadOpened = false;
    var generalDepositPageOpened = false;
    var payAgainOpened = false;
    var contactOpened = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TenantDashboardOverview(
            tenantId: 'tenant-current',
            tenantName: 'Asha',
            propertyName: 'Current Property',
            propertyAddress: '',
            roomNumber: 'Flat 12',
            currentBill: null,
            payments: const [],
            leasesStream: Stream.value(const <Map<String, dynamic>>[]),
            securityDeposit: _deposit(status: 'unpaid'),
            latestSecurityDepositAttempt: _depositAttempt(
              rejectionReason: 'UTR does not match the screenshot.',
            ),
            landlordContactPhone: '+919876543210',
            onRefresh: () async {},
            onRetryBills: () {},
            onRetryPayments: () {},
            onOpenBill: (_) {},
            onOpenPaymentHistory: () {},
            onOpenSecurityDeposit: () => generalDepositPageOpened = true,
            onPaySecurityDeposit: (_) => payAgainOpened = true,
            onReuploadSecurityDepositProof: () => reuploadOpened = true,
            onContactLandlord: () => contactOpened = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Payment rejected'), findsOneWidget);
    expect(
      find.text('Landlord feedback: UTR does not match the screenshot.'),
      findsOneWidget,
    );
    expect(
      find.text("Already paid? Don't pay again, just upload correct proof."),
      findsOneWidget,
    );
    expect(find.text('Pay Deposit'), findsNothing);
    expect(find.text('Re-upload proof'), findsOneWidget);

    await tester.ensureVisible(
      find.byKey(const Key('tenant-dashboard-reupload-deposit-proof')),
    );
    await tester.tap(
      find.byKey(const Key('tenant-dashboard-reupload-deposit-proof')),
    );
    expect(reuploadOpened, isTrue);
    expect(generalDepositPageOpened, isFalse);

    await tester.tap(
      find.byKey(const Key('tenant-dashboard-pay-deposit-again')),
    );
    expect(payAgainOpened, isTrue);

    final contactButton = find.byKey(
      const Key('tenant-dashboard-contact-landlord'),
    );
    await tester.ensureVisible(contactButton);
    await tester.pumpAndSettle();
    await tester.tap(contactButton);
    expect(contactOpened, isTrue);
  });

  testWidgets('orders rejected rent ahead of deposit due', (tester) async {
    final bill = _bill(
      billingMonth: _month(DateTime.now()),
      dueDate: _dateOnly(DateTime.now().add(const Duration(days: 3))),
      status: 'due',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TenantDashboardOverview(
            tenantId: 'tenant-current',
            tenantName: 'Asha',
            propertyName: 'Current Property',
            propertyAddress: '',
            roomNumber: 'Flat 12',
            currentBill: bill,
            payments: [
              _payment(
                status: 'rejected',
                rejectionReason: 'Incorrect UTR/reference number',
              ),
            ],
            leasesStream: Stream.value(const <Map<String, dynamic>>[]),
            securityDeposit: _deposit(status: 'unpaid'),
            onRefresh: () async {},
            onRetryBills: () {},
            onRetryPayments: () {},
            onOpenBill: (_) {},
            onOpenPaymentHistory: () {},
            onOpenSecurityDeposit: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final rentTop = tester.getTopLeft(
      find.byKey(const Key('tenant-dashboard-hero-card')),
    );
    final depositTop = tester.getTopLeft(
      find.byKey(const Key('tenant-dashboard-security-deposit-card')),
    );
    expect(rentTop.dy, lessThan(depositTop.dy));
    expect(find.text('Re-upload proof'), findsOneWidget);
    expect(find.text('Retry payment'), findsNothing);
  });

  testWidgets('renders lease and bill values from the provided records', (
    tester,
  ) async {
    var rentOpened = false;
    final now = DateTime.now();
    final bill = _bill(
      billingMonth: _month(now),
      dueDate: _dateOnly(now.add(const Duration(days: 2))),
      status: 'due',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TenantDashboardOverview(
            tenantId: 'tenant-current',
            tenantName: 'Asha',
            propertyName: 'Current Property',
            propertyAddress: 'Live Address, Bengaluru',
            roomNumber: 'Flat 12',
            currentBill: bill,
            payments: [
              _payment(
                status: 'verified',
                rentChargeId: 'charge-previous',
                billingMonth: '2026-10',
              ),
            ],
            leasesStream: Stream.value(const <Map<String, dynamic>>[]),
            onRefresh: () async {},
            onRetryBills: () {},
            onRetryPayments: () {},
            onOpenBill: (_) => rentOpened = true,
            onOpenPaymentHistory: () {},
            onOpenSecurityDeposit: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final hero = tester.widget<Container>(
      find.byKey(const Key('tenant-dashboard-hero-card')),
    );
    expect((hero.decoration! as BoxDecoration).color, const Color(0xFF0C4A42));
    final paySurface = tester.widget<Material>(
      find.byKey(const Key('tenant-dashboard-pay-rent-surface')),
    );
    expect(paySurface.color, Colors.white);
    expect(paySurface.borderRadius, BorderRadius.circular(40));

    expect(find.textContaining('Hi Asha'), findsOneWidget);
    expect(find.text('Current Property'), findsOneWidget);
    expect(find.textContaining('Room Flat 12'), findsOneWidget);
    expect(find.textContaining('Live Address, Bengaluru'), findsOneWidget);
    expect(
      tester
          .widget<Text>(
            find.byKey(const Key('tenant-dashboard-current-bill-total')),
          )
          .data,
      '18,000',
    );
    expect(find.textContaining('Due in 2 days'), findsOneWidget);
    expect(find.text('October 2024'), findsNothing);
    expect(find.text('Green Glen Palms'), findsNothing);
    expect(find.text('₹24,354'), findsNothing);

    await tester.ensureVisible(
      find.byKey(const Key('tenant-dashboard-pay-rent')),
    );
    await tester.tap(find.byKey(const Key('tenant-dashboard-pay-rent')));
    expect(rentOpened, isTrue);
  });

  testWidgets('allows paying a sent bill before its due date', (tester) async {
    var rentOpened = false;
    final bill = _bill(
      billingMonth: _month(DateTime.now()),
      dueDate: _dateOnly(DateTime.now().add(const Duration(days: 6))),
      status: 'finalized',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TenantDashboardOverview(
            tenantId: 'tenant-current',
            tenantName: 'Asha',
            propertyName: 'Current Property',
            propertyAddress: '',
            roomNumber: 'Flat 12',
            currentBill: bill,
            payments: const [],
            leasesStream: Stream.value(const <Map<String, dynamic>>[]),
            onRefresh: () async {},
            onRetryBills: () {},
            onRetryPayments: () {},
            onOpenBill: (_) => rentOpened = true,
            onOpenPaymentHistory: () {},
            onOpenSecurityDeposit: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Due in 6 days'), findsOneWidget);
    final payButton = find.byKey(const Key('tenant-dashboard-pay-rent'));
    await tester.ensureVisible(payButton);
    expect(payButton, findsOneWidget);
    expect(
      find.text('Payment is unavailable for this bill right now.'),
      findsNothing,
    );
    await tester.tap(payButton);
    expect(rentOpened, isTrue);
  });

  testWidgets('shows submitted payment review status without another pay CTA', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TenantDashboardOverview(
            tenantId: 'tenant-current',
            tenantName: 'Asha',
            propertyName: 'Current Property',
            propertyAddress: '',
            roomNumber: 'Flat 12',
            currentBill: _bill(
              billingMonth: _month(DateTime.now()),
              dueDate: _dateOnly(DateTime.now().add(const Duration(days: 2))),
              status: 'payment_pending',
            ),
            payments: [_payment(status: 'pending_verification')],
            leasesStream: Stream.value(const <Map<String, dynamic>>[]),
            onRefresh: () async {},
            onRetryBills: () {},
            onRetryPayments: () {},
            onOpenBill: (_) {},
            onOpenPaymentHistory: () {},
            onOpenSecurityDeposit: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('2. Pending confirmation'), findsOneWidget);
    expect(
      find.text('Payment submitted and pending landlord confirmation.'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('tenant-dashboard-pay-rent')), findsNothing);
    expect(
      find.byKey(const Key('tenant-dashboard-submit-upi-proof')),
      findsNothing,
    );
  });
}

SecurityDepositSummary _deposit({
  String status = 'partially_received',
  String? pendingAttemptId,
}) {
  return SecurityDepositSummary(
    leaseId: 'lease-current',
    tenantId: 'tenant-current',
    landlordId: 'landlord-current',
    propertyId: 'property-current',
    unitId: 'unit-current',
    amountRequiredPaise: 1600000,
    amountVerifiedPaise: 500000,
    status: status,
    pendingAttemptId: pendingAttemptId,
    tenantName: 'Asha',
    propertyName: 'Current Property',
    roomNumber: 'Flat 12',
  );
}

TenantRentBill _bill({
  required String billingMonth,
  required String dueDate,
  required String status,
}) {
  return TenantRentBill(
    id: 'charge-current',
    billingMonth: billingMonth,
    lineItems: const [
      BillingLineItem(type: 'rent', label: 'Base rent', amount: 1500000),
      BillingLineItem(
        type: 'maintenance',
        label: 'Society maintenance',
        amount: 300000,
      ),
    ],
    subtotal: 1800000,
    lateFineTotal: 0,
    adjustmentTotal: 0,
    total: 1800000,
    dueDate: dueDate,
    status: status,
    propertyId: 'property-current',
  );
}

TenantPaymentHistoryEntry _payment({
  required String status,
  String rentChargeId = 'charge-current',
  String? billingMonth,
  String? rejectionReason,
  String? rejectionExplanation,
}) {
  return TenantPaymentHistoryEntry(
    paymentId: 'payment-current',
    rentChargeId: rentChargeId,
    billingMonth: billingMonth ?? _month(DateTime.now()),
    amountPaise: 1800000,
    status: status,
    submittedAt: DateTime.now(),
    transactionRef: 'UTR123456',
    rejectionReason: rejectionReason,
    rejectionExplanation: rejectionExplanation,
  );
}

SecurityDepositAttempt _depositAttempt({
  String status = 'rejected',
  String? rejectionReason,
}) {
  return SecurityDepositAttempt(
    id: 'attempt-current',
    leaseId: 'lease-current',
    tenantId: 'tenant-current',
    landlordId: 'landlord-current',
    propertyId: 'property-current',
    unitId: 'unit-current',
    amountPaise: 500000,
    transactionRef: 'UTR123456789',
    status: status,
    submittedAt: DateTime.now(),
    paymentDate: _dateOnly(DateTime.now()),
    proofUrl: 'https://example.com/proof.png',
    tenantName: 'Asha',
    propertyName: 'Current Property',
    roomNumber: 'Flat 12',
    rejectionReason: rejectionReason,
  );
}

String _month(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}';

String _dateOnly(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';
