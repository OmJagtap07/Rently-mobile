import 'dart:async';

import 'package:app/dashboards/landlord/landlord_dashboard_overview.dart';
import 'package:app/design_system/rently_theme.dart';
import 'package:app/services/landlord_dashboard_repository.dart';
import 'package:app/services/landlord_financial_report_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('shows an explicit empty state when there are no properties', (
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

    await tester.scrollUntilVisible(find.text('No properties yet'), 240);
    expect(find.text('No properties yet'), findsOneWidget);
    expect(find.text('No financial reports yet'), findsOneWidget);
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

    expect(find.text('Properties'), findsOneWidget);
    expect(find.text('50%'), findsOneWidget);
    expect(find.text('2 of 4 occupied'), findsOneWidget);
    expect(find.text('Pending verification'), findsWidgets);
    expect(find.text('₹1,23,456.78'), findsWidgets);
    expect(find.text('₹5,000'), findsOneWidget);
    expect(find.text('Security deposits received'), findsOneWidget);
    expect(find.text('Deposit proofs pending'), findsOneWidget);
    expect(find.text('₹250'), findsOneWidget);
    expect(find.text('₹75'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Current Property'), 240);
    expect(find.text('Current Property'), findsWidgets);
    expect(reportRepository.requestedPropertyIds, [
      ['property-1'],
    ]);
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
    expect(find.text('3 of 3 occupied'), findsOneWidget);

    await tester.pumpWidget(
      _dashboardApp(
        landlordId: 'landlord-2',
        liveRepository: liveRepository,
        reportRepository: reportRepository,
      ),
    );
    await tester.pump();

    expect(find.text('Loading your property portfolio'), findsOneWidget);
    expect(find.text('3 of 3 occupied'), findsNothing);

    secondLandlordStream.add(_dashboardWithUnits(7, landlordId: 'landlord-2'));
    await tester.pumpAndSettle();
    expect(find.text('7 of 7 occupied'), findsOneWidget);
    expect(find.text('3 of 3 occupied'), findsNothing);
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
    expect(find.text('3 of 3 occupied'), findsOneWidget);

    await tester.tap(find.byTooltip('Refresh dashboard'));
    await tester.pump();

    expect(liveRepository.requestedLandlordIds, ['landlord-1', 'landlord-1']);
    refreshedStream.add(_dashboardWithUnits(8, landlordId: 'landlord-1'));
    await tester.pumpAndSettle();

    expect(find.text('8 of 8 occupied'), findsOneWidget);
    expect(find.text('3 of 3 occupied'), findsNothing);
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
}) {
  return MaterialApp(
    theme: RentlyTheme.light,
    darkTheme: RentlyTheme.dark,
    home: Scaffold(
      body: LandlordDashboardOverview(
        landlordId: landlordId,
        onAddProperty: _doNothing,
        onOpenProperty: (_) {},
        liveRepository: liveRepository,
        financialReportRepository: reportRepository,
      ),
    ),
  );
}

void _doNothing() {}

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
