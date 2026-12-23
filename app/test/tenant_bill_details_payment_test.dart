import 'package:app/dashboards/tenant/tenant_billing_screen.dart';
import 'package:app/services/monthly_billing_repository.dart';
import 'package:app/services/tenant_billing_repository.dart';
import 'package:app/services/tenant_payment_submission_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('shows payment option for a finalized bill before due date', (
    tester,
  ) async {
    const bill = TenantRentBill(
      id: 'rent-charge-2026-12',
      billingMonth: '2026-12',
      lineItems: [BillingLineItem(type: 'rent', label: 'Rent', amount: 5000)],
      subtotal: 5000,
      lateFineTotal: 0,
      adjustmentTotal: 0,
      total: 5000,
      dueDate: '2026-12-25',
      status: 'finalized',
      propertyId: 'property-current',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: TenantBillDetailsScreen(
          bill: bill,
          billingRepository: _FakeBillingRepository(bill),
          paymentService: _FakePaymentSubmissionService(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Pay rent by UPI'), findsOneWidget);
    expect(find.byKey(const Key('open-rent-payment-options')), findsOneWidget);
  });

  testWidgets('does not show payment option for a pending bill', (
    tester,
  ) async {
    const bill = TenantRentBill(
      id: 'rent-charge-2026-12',
      billingMonth: '2026-12',
      lineItems: [BillingLineItem(type: 'rent', label: 'Rent', amount: 5000)],
      subtotal: 5000,
      lateFineTotal: 0,
      adjustmentTotal: 0,
      total: 5000,
      dueDate: '2026-12-25',
      status: 'payment_pending',
      propertyId: 'property-current',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: TenantBillDetailsScreen(
          bill: bill,
          billingRepository: _FakeBillingRepository(bill),
          paymentService: _FakePaymentSubmissionService(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Pay rent by UPI'), findsNothing);
    expect(find.byKey(const Key('open-rent-payment-options')), findsNothing);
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

class _FakePaymentSubmissionService implements TenantPaymentSubmissionService {
  @override
  String get authenticatedTenantId => 'tenant-current';

  @override
  Stream<String?> get authenticatedUserChanges =>
      Stream<String?>.value('tenant-current');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
