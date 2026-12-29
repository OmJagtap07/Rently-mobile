import 'dart:typed_data';

import 'package:app/dashboards/landlord/landlord_billing_screen.dart';
import 'package:app/services/billing_cycle_settings_repository.dart';
import 'package:app/services/landlord_billing_ledger_repository.dart';
import 'package:app/services/landlord_payment_review_repository.dart';
import 'package:app/services/monthly_billing_repository.dart';
import 'package:app/services/security_deposit_repository.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('opens payment review inside the Billing Reviews tab', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LandlordBillingScreen(
            monthlyBillingRepository: _MonthlyBillingRepository(),
            ledgerRepository: _LedgerRepository(),
            settingsRepository: _BillingSettingsRepository(),
            paymentReviewRepository: _EmptyPaymentReviewRepository(),
            securityDepositRepository: _EmptySecurityDepositRepository(),
            initialTabIndex: 3,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Reviews'), findsOneWidget);
    expect(find.text('All caught up'), findsOneWidget);
    expect(find.text('Payment review is not configured.'), findsNothing);
  });

  testWidgets('Bills tab shows the styled current bill and saved breakdown', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LandlordBillingScreen(
            monthlyBillingRepository: _SampleMonthlyBillingRepository(),
            ledgerRepository: _LedgerRepository(),
            settingsRepository: _BillingSettingsRepository(),
            initialDate: DateTime(2026, 12),
            initialTabIndex: 1,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Billing'), findsOneWidget);
    expect(find.text('December 2026'), findsOneWidget);
    expect(
      find.text('Each tenant has an individually configured monthly due day.'),
      findsOneWidget,
    );
    expect(find.text('Tenant Asha'), findsOneWidget);
    expect(find.text('Rent'), findsOneWidget);
    expect(find.text('Electricity'), findsOneWidget);
    expect(find.byKey(const Key('view-bill-lease-asha')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('View bill opens the redesigned bill details screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LandlordBillingScreen(
            monthlyBillingRepository: _SampleMonthlyBillingRepository(),
            ledgerRepository: _LedgerRepository(),
            settingsRepository: _BillingSettingsRepository(),
            initialDate: DateTime(2026, 12),
            initialTabIndex: 1,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final viewBillButton = find.byKey(const Key('view-bill-lease-asha'));
    await tester.ensureVisible(viewBillButton);
    await tester.tap(viewBillButton);
    await tester.pumpAndSettle();

    expect(find.text('RENT BILL'), findsOneWidget);
    expect(find.text('December 2026'), findsOneWidget);
    expect(find.text('Tenant Asha'), findsOneWidget);
    expect(find.text('Lake House'), findsOneWidget);
    expect(find.text('Electricity'), findsOneWidget);
  });

  testWidgets('Deposits tab shows held totals without inventing settlements', (
    tester,
  ) async {
    const lease = BillingLedgerLease(
      id: 'lease-asha',
      tenantId: 'tenant-asha',
      propertyId: 'property-current',
      unitId: 'unit-101',
      tenantName: 'Asha',
      propertyName: 'Lake House',
      roomNumber: '101',
      status: 'active',
    );
    final snapshot = BillingLedgerSnapshot(
      leases: const [lease],
      rentCharges: const [],
      paymentAttempts: const [],
      securityDeposits: const [
        SecurityDepositSummary(
          leaseId: 'lease-asha',
          tenantId: 'tenant-asha',
          landlordId: 'landlord',
          propertyId: 'property-current',
          unitId: 'unit-101',
          amountRequiredPaise: 100000,
          amountVerifiedPaise: 75000,
          status: 'partially_received',
          pendingAttemptId: null,
          tenantName: 'Asha',
          propertyName: 'Lake House',
          roomNumber: '101',
        ),
      ],
      depositAttempts: const [],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LandlordBillingScreen(
            monthlyBillingRepository: _MonthlyBillingRepository(),
            ledgerRepository: _LedgerRepository(snapshot: snapshot),
            settingsRepository: _BillingSettingsRepository(),
            initialDate: DateTime(2026, 12),
            initialTabIndex: 2,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('billing-deposits-held')), findsOneWidget);
    expect(find.text('₹750'), findsNWidgets(2));
    expect(find.text('Refunded'), findsOneWidget);
    expect(find.text('₹0'), findsNWidgets(2));
    expect(find.text('Asha'), findsOneWidget);
    expect(
      find.textContaining('No deposit settlement amounts are inferred.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('saves the PDF export instead of opening a share sheet', (
    tester,
  ) async {
    String? savedName;
    Uint8List? savedBytes;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LandlordBillingScreen(
            monthlyBillingRepository: _MonthlyBillingRepository(),
            ledgerRepository: _LedgerRepository(),
            settingsRepository: _BillingSettingsRepository(),
            initialDate: DateTime(2026, 12),
            savePdfAs: ({required name, required bytes}) async {
              savedName = name;
              savedBytes = bytes;
              return '/Downloads/$name.pdf';
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('billing-ledger-export-pdf')));
    await tester.pumpAndSettle();
    expect(find.text('Export PDF report'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('pdf-export-confirm')));
    await tester.pumpAndSettle();

    expect(savedName, 'rently-ledger-2026-12-01-2026-12-31');
    expect(_LedgerRepository.lastStartDate, DateTime(2026, 12, 1));
    expect(_LedgerRepository.lastEndDate, DateTime(2026, 12, 31));
    expect(savedBytes, isNotNull);
    expect(String.fromCharCodes(savedBytes!.take(4)), '%PDF');
    expect(find.text('PDF saved successfully.'), findsOneWidget);
  });

  testWidgets('exports a yearly PDF for the selected year', (tester) async {
    String? savedName;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LandlordBillingScreen(
            monthlyBillingRepository: _MonthlyBillingRepository(),
            ledgerRepository: _LedgerRepository(),
            settingsRepository: _BillingSettingsRepository(),
            initialDate: DateTime(2026, 12),
            savePdfAs: ({required name, required bytes}) async {
              savedName = name;
              return '/Downloads/$name.pdf';
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('billing-ledger-export-pdf')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pdf-export-period')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Yearly report').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pdf-export-confirm')));
    await tester.pumpAndSettle();

    expect(savedName, 'rently-ledger-2026-01-01-2026-12-31');
    expect(_LedgerRepository.lastStartDate, DateTime(2026, 1, 1));
    expect(_LedgerRepository.lastEndDate, DateTime(2026, 12, 31));
  });

  testWidgets('offers a multi-month PDF report period', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LandlordBillingScreen(
            monthlyBillingRepository: _MonthlyBillingRepository(),
            ledgerRepository: _LedgerRepository(),
            settingsRepository: _BillingSettingsRepository(),
            initialDate: DateTime(2026, 12),
            savePdfAs: ({required name, required bytes}) async =>
                '/Downloads/$name.pdf',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('billing-ledger-export-pdf')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pdf-export-period')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Multiple months').last);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('pdf-export-start-month')), findsOneWidget);
    expect(find.byKey(const Key('pdf-export-end-month')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('PDF period picker fits a phone-width screen', (tester) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LandlordBillingScreen(
            monthlyBillingRepository: _MonthlyBillingRepository(),
            ledgerRepository: _LedgerRepository(),
            settingsRepository: _BillingSettingsRepository(),
            initialDate: DateTime(2026, 12),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('billing-ledger-export-pdf')));
    await tester.pumpAndSettle();

    expect(find.text('Export PDF report'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('saves filtered ledger rows as CSV', (tester) async {
    tester.view.physicalSize = const Size(900, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    String? savedName;
    String? savedCsv;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LandlordBillingScreen(
            monthlyBillingRepository: _MonthlyBillingRepository(),
            ledgerRepository: _LedgerRepository(
              snapshot: _snapshotWithTwoTenants(),
            ),
            settingsRepository: _BillingSettingsRepository(),
            initialDate: DateTime(2026, 12),
            saveCsvAs: ({required name, required bytes}) async {
              savedName = name;
              savedCsv = String.fromCharCodes(bytes);
              return '/Downloads/$name.csv';
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('billing-ledger-toggle-filters')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('billing-ledger-tenant-filter')).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Asha · 101').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('billing-ledger-export-csv')));
    await tester.pumpAndSettle();

    expect(savedName, 'rently-ledger-2026-12');
    expect(savedCsv, contains('Asha'));
    expect(savedCsv, isNot(contains('Bina')));
    expect(find.text('CSV saved successfully.'), findsOneWidget);
  });

  testWidgets('keeps ledger controls visible without a bottom overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(title: const Text('Portfolio')),
          body: LandlordBillingScreen(
            monthlyBillingRepository: _MonthlyBillingRepository(),
            ledgerRepository: _LedgerRepository(),
            settingsRepository: _BillingSettingsRepository(),
            initialDate: DateTime(2026, 12),
          ),
          bottomNavigationBar: const SizedBox(height: 64),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Expected'), findsOneWidget);
    expect(find.text('Collected'), findsOneWidget);
    expect(find.byKey(const Key('billing-ledger-export-csv')), findsOneWidget);
    expect(find.byKey(const Key('billing-ledger-export-pdf')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('filters are collapsed initially and can be expanded', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LandlordBillingScreen(
            monthlyBillingRepository: _MonthlyBillingRepository(),
            ledgerRepository: _LedgerRepository(),
            settingsRepository: _BillingSettingsRepository(),
            initialDate: DateTime(2026, 12),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const Key('billing-ledger-property-filter')),
      findsNothing,
    );
    await tester.tap(find.byKey(const Key('billing-ledger-toggle-filters')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('billing-ledger-property-filter')),
      findsWidgets,
    );
    expect(tester.takeException(), isNull);
  });
}

class _LedgerRepository implements LandlordBillingLedgerRepository {
  static DateTime? lastStartDate;
  static DateTime? lastEndDate;

  _LedgerRepository({
    this.snapshot = const BillingLedgerSnapshot(
      leases: [],
      rentCharges: [],
      paymentAttempts: [],
      securityDeposits: [],
      depositAttempts: [],
    ),
  });

  final BillingLedgerSnapshot snapshot;

  @override
  Future<BillingLedgerSnapshot> load({
    required DateTime startDate,
    required DateTime endDate,
  }) async {
    lastStartDate = startDate;
    lastEndDate = endDate;
    return snapshot;
  }

  @override
  Future<bool> sendReminder(String rentChargeId) async => true;
}

class _BillingSettingsRepository implements BillingCycleSettingsRepository {
  @override
  Future<BillingCycleSettings> load() async => BillingCycleSettings.defaults;

  @override
  Future<BillingCycleSettings> save({
    required int draftDay,
    required int sendDay,
  }) async => BillingCycleSettings(
    draftDay: draftDay,
    sendDay: sendDay,
    timeZone: 'Asia/Kolkata',
    configured: true,
  );
}

class _MonthlyBillingRepository implements MonthlyBillingRepository {
  @override
  Stream<List<BillingLease>> watchLandlordLeases() =>
      Stream.value(const <BillingLease>[]);

  @override
  Stream<Map<String, RentChargeRecord>> watchChargesForMonth(
    String billingMonth,
  ) => Stream.value(const <String, RentChargeRecord>{});

  @override
  Future<String> saveDraft({
    required BillingLease lease,
    required String billingMonth,
    required List<BillingLineItem> lineItems,
    required Timestamp? expectedUpdatedAt,
  }) async => 'charge-id';

  @override
  Future<FinalizedRentCharge> finalize(String rentChargeId) async =>
      const FinalizedRentCharge(total: 0, dueDate: '2026-12-01');

  @override
  int calculateSubtotal(List<BillingLineItem> lineItems) =>
      lineItems.fold(0, (total, item) => total + item.amount);
}

class _SampleMonthlyBillingRepository implements MonthlyBillingRepository {
  static const _lease = BillingLease(
    id: 'lease-asha',
    tenantId: 'tenant-asha',
    landlordId: 'landlord',
    propertyId: 'property-current',
    unitId: 'unit-101',
    tenantName: 'Tenant Asha',
    propertyName: 'Lake House',
    roomNumber: '101',
    currentBaseRent: 50000,
    rentDueDay: 1,
  );

  static const _charge = RentChargeRecord(
    id: 'lease-asha',
    status: 'sent',
    lineItems: [
      BillingLineItem(type: 'rent', label: 'Rent', amount: 50000),
      BillingLineItem(type: 'electricity', label: 'Electricity', amount: 30000),
    ],
    subtotal: 80000,
    total: 80000,
    dueDate: '2026-12-01',
  );

  @override
  Stream<List<BillingLease>> watchLandlordLeases() =>
      Stream.value(const [_lease]);

  @override
  Stream<Map<String, RentChargeRecord>> watchChargesForMonth(
    String billingMonth,
  ) => Stream.value(const {'lease-asha': _charge});

  @override
  Future<String> saveDraft({
    required BillingLease lease,
    required String billingMonth,
    required List<BillingLineItem> lineItems,
    required Timestamp? expectedUpdatedAt,
  }) async => 'charge-id';

  @override
  Future<FinalizedRentCharge> finalize(String rentChargeId) async =>
      const FinalizedRentCharge(total: 0, dueDate: '2026-12-01');

  @override
  int calculateSubtotal(List<BillingLineItem> lineItems) =>
      lineItems.fold(0, (total, item) => total + item.amount);
}

class _EmptyPaymentReviewRepository implements LandlordPaymentReviewRepository {
  @override
  Stream<List<LandlordPaymentReview>> watchPendingPayments() =>
      Stream.value(const []);

  @override
  Future<DateTime?> fetchLastReviewedAt() async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _EmptySecurityDepositRepository implements SecurityDepositRepository {
  @override
  Stream<List<SecurityDepositAttempt>> watchPendingLandlordAttempts() =>
      Stream.value(const []);

  @override
  Future<DateTime?> fetchLastReviewedAt() async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

BillingLedgerSnapshot _snapshotWithTwoTenants() {
  const firstLease = BillingLedgerLease(
    id: 'lease-asha',
    tenantId: 'tenant-asha',
    propertyId: 'property-current',
    unitId: 'unit-101',
    tenantName: 'Asha',
    propertyName: 'Lake House',
    roomNumber: '101',
    status: 'active',
  );
  const secondLease = BillingLedgerLease(
    id: 'lease-bina',
    tenantId: 'tenant-bina',
    propertyId: 'property-current',
    unitId: 'unit-102',
    tenantName: 'Bina',
    propertyName: 'Lake House',
    roomNumber: '102',
    status: 'active',
  );
  const firstLineItem = BillingLedgerLineItem(
    type: 'rent',
    label: 'Rent',
    amountPaise: 100000,
  );
  const secondLineItem = BillingLedgerLineItem(
    type: 'rent',
    label: 'Rent',
    amountPaise: 200000,
  );

  return BillingLedgerSnapshot(
    leases: const [firstLease, secondLease],
    rentCharges: [
      BillingLedgerRentCharge(
        id: 'charge-asha',
        leaseId: firstLease.id,
        tenantId: firstLease.tenantId,
        propertyId: firstLease.propertyId,
        unitId: firstLease.unitId,
        billingMonth: '2026-12',
        status: 'finalized',
        lineItems: const [firstLineItem],
        totalPaise: firstLineItem.amountPaise,
        dueDate: '2026-12-25',
        createdAt: DateTime(2026, 12, 1),
      ),
      BillingLedgerRentCharge(
        id: 'charge-bina',
        leaseId: secondLease.id,
        tenantId: secondLease.tenantId,
        propertyId: secondLease.propertyId,
        unitId: secondLease.unitId,
        billingMonth: '2026-12',
        status: 'finalized',
        lineItems: const [secondLineItem],
        totalPaise: secondLineItem.amountPaise,
        dueDate: '2026-12-25',
        createdAt: DateTime(2026, 12, 1),
      ),
    ],
    paymentAttempts: const [],
    securityDeposits: const [],
    depositAttempts: const [],
  );
}
