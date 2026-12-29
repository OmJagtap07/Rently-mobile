import 'package:app/dashboards/tenant/tenant_my_rent_screen.dart';
import 'package:app/dashboards/tenant/tenant_repair_screen.dart';
import 'package:app/services/monthly_billing_repository.dart';
import 'package:app/services/tenant_billing_repository.dart';
import 'package:app/services/tenant_payment_history_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('repair page uses the supplied tenancy and contact actions', (
    tester,
  ) async {
    var called = false;
    var whatsappOpened = false;
    await tester.pumpWidget(
      MaterialApp(
        home: TenantRepairScreen(
          propertyName: 'Maple House',
          unitLabel: 'Unit 4',
          landlordName: 'A landlord',
          phone: '+919876543210',
          address: 'Indiranagar',
          onCall: () => called = true,
          onWhatsApp: () => whatsappOpened = true,
        ),
      ),
    );

    expect(find.text('Repair requests are being upgraded'), findsOneWidget);
    expect(find.textContaining('Maple House'), findsOneWidget);
    await tester.ensureVisible(
      find.byKey(const Key('tenant-repair-call-landlord')),
    );
    await tester.tap(find.byKey(const Key('tenant-repair-call-landlord')));
    await tester.drag(find.byType(ListView), const Offset(0, -180));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const Key('tenant-repair-whatsapp-landlord')),
    );
    await tester.tap(find.byKey(const Key('tenant-repair-whatsapp-landlord')));
    expect(called, isTrue);
    expect(whatsappOpened, isTrue);
  });

  testWidgets('My Rent page shows live lease and bill information', (
    tester,
  ) async {
    final bill = TenantRentBill(
      id: 'charge-2026-12',
      billingMonth: '2026-12',
      lineItems: const [
        BillingLineItem(type: 'rent', label: 'Rent', amount: 2000000),
      ],
      subtotal: 2000000,
      lateFineTotal: 0,
      adjustmentTotal: 0,
      total: 2000000,
      dueDate: '2026-12-25',
      status: 'finalized',
      propertyId: 'property-1',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: TenantMyRentScreen(
          propertyName: 'Maple House',
          unitLabel: 'Unit 4',
          address: 'Indiranagar, Bengaluru',
          joiningDate: '2026-01-01',
          monthlyRentPaise: 2000000,
          rentDueDay: 25,
          landlordName: 'Your landlord',
          landlordPhone: '+919876543210',
          billingRepository: _FakeBillingRepository(bill),
          paymentHistoryRepository: _FakePaymentHistoryRepository(),
          securityDeposit: null,
          securityDepositError: null,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('My Rent'), findsOneWidget);
    expect(find.text('Maple House · Unit 4'), findsOneWidget);
    expect(find.text('Indiranagar, Bengaluru'), findsOneWidget);
    expect(find.text('₹20,000'), findsNWidgets(2));
    expect(find.text('Rent due on the 25th of each month'), findsOneWidget);
    expect(find.text('December 2026'), findsOneWidget);
    expect(find.text('Due'), findsOneWidget);
  });

  testWidgets('My Rent history filters rejected attempts and shows reasons', (
    tester,
  ) async {
    final bill = TenantRentBill(
      id: 'charge-2026-12',
      billingMonth: '2026-12',
      lineItems: const [
        BillingLineItem(type: 'rent', label: 'Rent', amount: 2000000),
      ],
      subtotal: 2000000,
      lateFineTotal: 0,
      adjustmentTotal: 0,
      total: 2000000,
      dueDate: '2026-12-25',
      status: 'finalized',
      propertyId: 'property-1',
    );
    final payments = _FakePaymentHistoryRepository([
      TenantPaymentHistoryEntry(
        paymentId: 'payment-rejected',
        rentChargeId: 'charge-2026-10',
        billingMonth: '2026-10',
        amountPaise: 2000000,
        status: 'rejected',
        submittedAt: DateTime(2026, 10, 5),
        transactionRef: '123456789012',
        paymentDate: '2026-10-05',
        rejectionReason: 'UTR mismatch',
      ),
      TenantPaymentHistoryEntry(
        paymentId: 'payment-verified',
        rentChargeId: 'charge-2026-09',
        billingMonth: '2026-09',
        amountPaise: 2000000,
        status: 'verified',
        submittedAt: DateTime(2026, 9, 5),
        transactionRef: '123456789013',
        paymentDate: '2026-09-05',
      ),
    ]);

    await tester.pumpWidget(
      MaterialApp(
        home: TenantMyRentScreen(
          propertyName: 'Maple House',
          unitLabel: 'Unit 4',
          address: '',
          joiningDate: '2026-01-01',
          monthlyRentPaise: 2000000,
          rentDueDay: 25,
          landlordName: 'Your landlord',
          landlordPhone: '',
          billingRepository: _FakeBillingRepository(bill),
          paymentHistoryRepository: payments,
          securityDeposit: null,
          securityDepositError: null,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Rejected'));
    await tester.pumpAndSettle();

    expect(find.textContaining('UTR mismatch'), findsOneWidget);
    expect(find.text('September 2026'), findsNothing);
  });

  testWidgets('settled history opens the detailed receipt screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: TenantMyRentScreen(
          propertyName: 'Maple House',
          unitLabel: 'Unit 4',
          address: '',
          joiningDate: '2026-01-01',
          monthlyRentPaise: 2000000,
          rentDueDay: 25,
          landlordName: 'Morgan Landlord',
          tenantName: 'Ada Tenant',
          landlordPhone: '',
          billingRepository: _FakeBillingRepository(
            TenantRentBill(
              id: 'charge-2026-12',
              billingMonth: '2026-12',
              lineItems: const [
                BillingLineItem(type: 'rent', label: 'Rent', amount: 2000000),
              ],
              subtotal: 2000000,
              lateFineTotal: 0,
              adjustmentTotal: 0,
              total: 2000000,
              dueDate: '2026-12-25',
              status: 'paid',
            ),
          ),
          paymentHistoryRepository: _FakePaymentHistoryRepository([
            TenantPaymentHistoryEntry(
              paymentId: 'payment-verified',
              rentChargeId: 'charge-2026-12',
              billingMonth: '2026-12',
              amountPaise: 2000000,
              status: 'verified',
              submittedAt: DateTime(2026, 12, 4),
              paymentDate: '2026-12-04',
              transactionRef: '123456789012',
            ),
          ]),
          securityDeposit: null,
          securityDepositError: null,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final receiptButton = find.byKey(const Key('tenant-rent-receipt-2026-12'));
    await tester.ensureVisible(receiptButton);
    await tester.tap(receiptButton);
    await tester.pumpAndSettle();

    expect(find.text('Bill Receipt'), findsOneWidget);
    expect(find.text('Ada Tenant'), findsOneWidget);
    expect(find.text('123456789012'), findsOneWidget);
  });
}

class _FakeBillingRepository implements TenantBillingRepository {
  _FakeBillingRepository(this.bill);

  final TenantRentBill bill;

  @override
  Stream<List<TenantRentBill>> watchTenantBills() => Stream.value([bill]);

  @override
  Future<TenantRentBill?> fetchTenantBillFromServer(String billId) async =>
      billId == bill.id ? bill : null;
}

class _FakePaymentHistoryRepository implements TenantPaymentHistoryRepository {
  _FakePaymentHistoryRepository([this.entries = const []]);

  final List<TenantPaymentHistoryEntry> entries;

  @override
  Stream<List<TenantPaymentHistoryEntry>> watchTenantPayments() =>
      Stream.value(entries);
}
