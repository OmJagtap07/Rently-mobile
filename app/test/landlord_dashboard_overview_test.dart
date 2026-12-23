import 'dart:async';

import 'package:app/dashboards/landlord/landlord_dashboard_overview.dart';
import 'package:app/design_system/rently_theme.dart';
import 'package:app/services/landlord_dashboard_repository.dart';
import 'package:app/services/landlord_financial_report_repository.dart';
import 'package:app/services/landlord_payment_review_repository.dart';
import 'package:app/services/security_deposit_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('shows the designed empty state when there are no properties', (
    tester,
  ) async {
    final liveRepository = _FakeDashboardRepository(
      Stream.value(_emptyDashboard),
    );
    final reportRepository = _FakeFinancialReportRepository();

    await tester.pumpWidget(
      _dashboardApp(
        liveRepository: liveRepository,
        reportRepository: reportRepository,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No financial reports yet'), findsOneWidget);
    expect(find.text('Add property'), findsOneWidget);
    expect(reportRepository.calls, 0);
    expect(liveRepository.requestedLandlordIds, ['landlord-1']);
  });

  testWidgets('renders dashboard values from live and report repositories', (
    tester,
  ) async {
    final liveRepository = _FakeDashboardRepository(
      Stream.value(
        LandlordDashboardLiveData(
          properties: [
            LandlordDashboardProperty(
              id: 'property-1',
              name: 'Current Property',
              address: 'Current Address',
              joinCode: 'ACTUALCODE',
              financialRevision: 3,
              data: const {'landlordId': 'landlord-1'},
            ),
          ],
          totalUnits: 4,
          occupiedUnits: 2,
          pendingPaymentCount: 1,
          recentPayments: [
            LandlordDashboardPaymentActivity(
              id: 'payment-1',
              amountPaise: 12345678,
              status: 'pending_verification',
              submittedAt: DateTime.utc(2026, 11, 12, 8),
              propertyId: 'property-1',
              propertyName: 'Current Property',
            ),
          ],
        ),
      ),
    );
    final reportRepository = _FakeFinancialReportRepository(
      LandlordFinancialReportTotals(
        billed: const FinancialReportMetric(amountPaise: 200000, count: 2),
        verifiedCollections: const FinancialReportMetric(
          amountPaise: 12345678,
          count: 2,
        ),
        pendingVerification: const FinancialReportMetric(
          amountPaise: 10000,
          count: 1,
        ),
        outstanding: const FinancialReportMetric(amountPaise: 500000, count: 1),
        overdue: const FinancialReportMetric(amountPaise: 0, count: 0),
        expenses: const FinancialReportMetric(amountPaise: 0, count: 0),
        securityDepositsReceived: const FinancialReportMetric(
          amountPaise: 25000,
          count: 2,
        ),
        securityDepositsPending: const FinancialReportMetric(
          amountPaise: 7500,
          count: 1,
        ),
      ),
    );

    await tester.pumpWidget(
      _dashboardApp(
        liveRepository: liveRepository,
        reportRepository: reportRepository,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('50.0% occupied'), findsOneWidget);
    expect(find.textContaining('2 / 4 units'), findsOneWidget);
    expect(find.text('Pending Review'), findsWidgets);
    expect(find.text('₹1,23,456.78'), findsWidgets);
    expect(find.text('Recent Financial Activity'), findsOneWidget);
    expect(find.text('Current Property'), findsOneWidget);
    expect(reportRepository.requestedPropertyIds, [
      ['property-1'],
    ]);
  });

  testWidgets('pending payment action opens the review flow', (tester) async {
    var reviewOpened = false;
    await tester.pumpWidget(
      _dashboardApp(
        liveRepository: _FakeDashboardRepository(
          Stream.value(
            LandlordDashboardLiveData(
              properties: [
                LandlordDashboardProperty(
                  id: 'property-1',
                  name: 'Current Property',
                  address: 'Current Address',
                  joinCode: 'ACTUALCODE',
                  financialRevision: 1,
                  data: const {'landlordId': 'landlord-1'},
                ),
              ],
              totalUnits: 1,
              occupiedUnits: 1,
              pendingPaymentCount: 1,
              recentPayments: const [],
            ),
          ),
        ),
        reportRepository: _FakeFinancialReportRepository(),
        paymentReviewRepository: _FakePaymentReviewRepository([_pendingReview]),
        onReviewPayments: () => reviewOpened = true,
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Review Proof'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Review Proof'));

    expect(reviewOpened, isTrue);
  });

  testWidgets('pending deposit is counted and opens deposit review', (
    tester,
  ) async {
    var reviewOpened = false;
    await tester.pumpWidget(
      _dashboardApp(
        liveRepository: _FakeDashboardRepository(
          Stream.value(
            LandlordDashboardLiveData(
              properties: [
                LandlordDashboardProperty(
                  id: 'property-1',
                  name: 'Current Property',
                  address: 'Current Address',
                  joinCode: 'ACTUALCODE',
                  financialRevision: 1,
                  data: const {'landlordId': 'landlord-1'},
                ),
              ],
              totalUnits: 1,
              occupiedUnits: 1,
              pendingPaymentCount: 0,
              recentPayments: const [],
            ),
          ),
        ),
        reportRepository: _FakeFinancialReportRepository(),
        pendingDepositAttemptsStream: Stream.value([_pendingDepositAttempt]),
        onReviewSecurityDeposits: () => reviewOpened = true,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('0 payments awaiting review'), findsOneWidget);
    expect(find.text('Action Required'), findsOneWidget);
    await tester.dragUntilVisible(
      find.text('Review Deposit'),
      find.byType(ListView).first,
      const Offset(0, -400),
    );
    await tester.pumpAndSettle();

    expect(find.text('₹8,750'), findsOneWidget);
    expect(find.text('1 Pending Review'), findsOneWidget);
    expect(find.text('Tenant on deposit'), findsOneWidget);

    await tester.tap(find.text('Review Deposit'));

    expect(reviewOpened, isTrue);
  });

  testWidgets('does not show the previous landlord while the next loads', (
    tester,
  ) async {
    final firstLandlordStream = StreamController<LandlordDashboardLiveData>();
    final secondLandlordStream = StreamController<LandlordDashboardLiveData>();
    addTearDown(firstLandlordStream.close);
    addTearDown(secondLandlordStream.close);
    final liveRepository = _LandlordStreamsRepository({
      'landlord-1': firstLandlordStream.stream,
      'landlord-2': secondLandlordStream.stream,
    });
    final reportRepository = _FakeFinancialReportRepository();

    await tester.pumpWidget(
      _dashboardApp(
        landlordId: 'landlord-1',
        liveRepository: liveRepository,
        reportRepository: reportRepository,
      ),
    );
    firstLandlordStream.add(_dashboardWithUnits(3, landlordId: 'landlord-1'));
    await tester.pumpAndSettle();
    expect(find.textContaining('3 / 3 units'), findsOneWidget);

    await tester.pumpWidget(
      _dashboardApp(
        landlordId: 'landlord-2',
        liveRepository: liveRepository,
        reportRepository: reportRepository,
      ),
    );
    await tester.pump();

    expect(find.text('Loading your property portfolio'), findsOneWidget);
    expect(find.textContaining('3 / 3 units'), findsNothing);

    secondLandlordStream.add(_dashboardWithUnits(7, landlordId: 'landlord-2'));
    await tester.pumpAndSettle();
    expect(find.textContaining('7 / 7 units'), findsOneWidget);
    expect(find.textContaining('3 / 3 units'), findsNothing);
    expect(liveRepository.requestedLandlordIds, ['landlord-1', 'landlord-2']);
  });

  testWidgets('refresh dashboard reloads live metrics', (tester) async {
    final initialStream = StreamController<LandlordDashboardLiveData>();
    final refreshedStream = StreamController<LandlordDashboardLiveData>();
    addTearDown(initialStream.close);
    addTearDown(refreshedStream.close);
    final liveRepository = _SequencedDashboardRepository([
      initialStream.stream,
      refreshedStream.stream,
    ]);

    await tester.pumpWidget(
      _dashboardApp(
        liveRepository: liveRepository,
        reportRepository: _FakeFinancialReportRepository(),
      ),
    );
    initialStream.add(_dashboardWithUnits(3, landlordId: 'landlord-1'));
    await tester.pumpAndSettle();
    expect(find.textContaining('3 / 3 units'), findsOneWidget);

    await tester.drag(find.byType(ListView).first, const Offset(0, 500));
    await tester.pumpAndSettle();

    expect(liveRepository.requestedLandlordIds, ['landlord-1', 'landlord-1']);
    refreshedStream.add(_dashboardWithUnits(8, landlordId: 'landlord-1'));
    await tester.pumpAndSettle();

    expect(find.textContaining('8 / 8 units'), findsOneWidget);
    expect(find.textContaining('3 / 3 units'), findsNothing);
  });

  testWidgets('displays a recoverable error when live queries fail', (
    tester,
  ) async {
    await tester.pumpWidget(
      _dashboardApp(
        liveRepository: _FakeDashboardRepository(
          Stream.error(StateError('permission-denied')),
        ),
        reportRepository: _FakeFinancialReportRepository(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Unable to load this information'), findsOneWidget);
    expect(find.textContaining('permission-denied'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
  });
}

Widget _dashboardApp({
  String landlordId = 'landlord-1',
  required LandlordDashboardRepository liveRepository,
  required LandlordFinancialReportRepository reportRepository,
  LandlordPaymentReviewRepository? paymentReviewRepository,
  Stream<List<SecurityDepositAttempt>>? pendingDepositAttemptsStream,
  VoidCallback? onReviewPayments,
  VoidCallback? onReviewSecurityDeposits,
}) {
  return MaterialApp(
    theme: RentlyTheme.light,
    home: Scaffold(
      body: LandlordDashboardOverview(
        landlordId: landlordId,
        onAddProperty: _doNothing,
        onOpenProperty: (_) {},
        onReviewPayments: onReviewPayments,
        onReviewSecurityDeposits: onReviewSecurityDeposits,
        liveRepository: liveRepository,
        financialReportRepository: reportRepository,
        paymentReviewRepository:
            paymentReviewRepository ?? const _FakePaymentReviewRepository([]),
        pendingDepositAttemptsStream: pendingDepositAttemptsStream,
      ),
    ),
  );
}

void _doNothing() {}

final _pendingReview = LandlordPaymentReview(
  paymentId: 'payment-review-1',
  rentChargeId: 'rent-charge-1',
  leaseId: 'lease-1',
  tenantId: 'tenant-1',
  landlordId: 'landlord-1',
  propertyId: 'property-1',
  unitId: 'unit-1',
  tenantName: 'Tenant from lease',
  propertyName: 'Current Property',
  roomNumber: '12',
  billingMonth: '2026-12',
  amountPaise: 2400000,
  amountDuePaise: 2400000,
  amountClaimedPaise: 2400000,
  attemptNumber: 1,
  transactionRef: 'UTR123456',
  submittedAt: DateTime.utc(2026, 12, 4, 10),
  proofUrl: 'https://res.cloudinary.com/example/image/upload/proof.jpg',
  leaseStatus: 'active',
);

final _pendingDepositAttempt = SecurityDepositAttempt(
  id: 'deposit-attempt-1',
  leaseId: 'lease-1',
  tenantId: 'tenant-1',
  landlordId: 'landlord-1',
  propertyId: 'property-1',
  unitId: 'unit-1',
  amountPaise: 875000,
  transactionRef: 'UTR-DEPOSIT-123',
  status: 'pending_verification',
  submittedAt: DateTime.utc(2026, 12, 4, 10),
  paymentDate: '2026-12-04',
  proofUrl: 'https://res.cloudinary.com/example/image/upload/deposit.jpg',
  tenantName: 'Tenant on deposit',
  propertyName: 'Current Property',
  roomNumber: '12',
);

const _emptyDashboard = LandlordDashboardLiveData(
  properties: [],
  totalUnits: 0,
  occupiedUnits: 0,
  pendingPaymentCount: 0,
  recentPayments: [],
);

LandlordDashboardLiveData _dashboardWithUnits(
  int unitCount, {
  required String landlordId,
}) {
  return LandlordDashboardLiveData(
    properties: [
      LandlordDashboardProperty(
        id: 'property-$unitCount',
        name: 'Property for $unitCount units',
        address: 'Current Address',
        joinCode: 'CODE$unitCount',
        financialRevision: 1,
        data: {'landlordId': landlordId},
      ),
    ],
    totalUnits: unitCount,
    occupiedUnits: unitCount,
    pendingPaymentCount: 0,
    recentPayments: const [],
  );
}

class _FakeDashboardRepository implements LandlordDashboardRepository {
  _FakeDashboardRepository(this.stream);

  final Stream<LandlordDashboardLiveData> stream;
  final requestedLandlordIds = <String>[];

  @override
  Stream<LandlordDashboardLiveData> watchOverview(String landlordId) {
    requestedLandlordIds.add(landlordId);
    return stream;
  }
}

class _LandlordStreamsRepository implements LandlordDashboardRepository {
  _LandlordStreamsRepository(this.streams);

  final Map<String, Stream<LandlordDashboardLiveData>> streams;
  final requestedLandlordIds = <String>[];

  @override
  Stream<LandlordDashboardLiveData> watchOverview(String landlordId) {
    requestedLandlordIds.add(landlordId);
    return streams[landlordId]!;
  }
}

class _SequencedDashboardRepository implements LandlordDashboardRepository {
  _SequencedDashboardRepository(this.streams);

  final List<Stream<LandlordDashboardLiveData>> streams;
  final requestedLandlordIds = <String>[];

  @override
  Stream<LandlordDashboardLiveData> watchOverview(String landlordId) {
    requestedLandlordIds.add(landlordId);
    return streams[requestedLandlordIds.length - 1];
  }
}

class _FakeFinancialReportRepository
    implements LandlordFinancialReportRepository {
  _FakeFinancialReportRepository([
    this.totals = LandlordFinancialReportTotals.zero,
  ]);

  final LandlordFinancialReportTotals totals;
  var calls = 0;
  final requestedPropertyIds = <List<String>>[];

  @override
  Future<LandlordFinancialReportTotals> loadForProperties({
    required String landlordId,
    required String month,
    required List<String> propertyIds,
  }) async {
    calls++;
    requestedPropertyIds.add(propertyIds);
    return totals;
  }
}

class _FakePaymentReviewRepository implements LandlordPaymentReviewRepository {
  const _FakePaymentReviewRepository(this.reviews);

  final List<LandlordPaymentReview> reviews;

  @override
  Stream<List<LandlordPaymentReview>> watchPendingPayments() =>
      Stream.value(reviews);

  @override
  Future<VerifyUpiPaymentResult> decidePayment(
    VerifyUpiPaymentRequest request,
  ) async {
    return VerifyUpiPaymentResult(
      paymentId: request.paymentId,
      decision: request.decision,
      rentChargeStatus: request.decision == 'accept' ? 'paid' : 'due',
    );
  }

  @override
  Future<DateTime?> fetchLastReviewedAt() async => null;

  @override
  Future<void> undoDecision({
    required String paymentId,
    required String reviewActionId,
  }) async {}
}
