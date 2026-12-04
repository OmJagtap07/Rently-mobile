import 'dart:async';
import 'dart:io';

import 'package:app/auth/auth_gate.dart';
import 'package:app/dashboards/landlord/landlord_dashboard_overview.dart';
import 'package:app/dashboards/landlord_dashboard_screen.dart';
import 'package:app/design_system/rently_theme.dart';
import 'diagnostics/dashboard_loading_diagnostics.dart';
import 'package:app/services/landlord_dashboard_repository.dart';
import 'package:app/services/landlord_financial_report_repository.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final diag = DashboardDiagnosticsService.instance;

  setUp(() {
    diag.clear();
  });

  testWidgets('Generates successful diagnostic trace with complete lifecycle', (
    tester,
  ) async {
    const correlationId = 'run_successful_controlled';
    diag.startRun(correlationId: correlationId);
    const landlordId = 'test_landlord_inv_001';

    // Simulate AuthGate lifecycle
    diag.recordEvent(
      eventName: 'auth_state_received',
      authenticatedUid: landlordId,
      details: {'hasUser': true},
    );
    diag.recordEvent(
      eventName: 'profile_lookup_started',
      authenticatedUid: landlordId,
    );
    diag.recordEvent(
      eventName: 'profile_lookup_completed',
      authenticatedUid: landlordId,
      details: {'exists': true, 'role': 'landlord'},
    );
    diag.recordEvent(
      eventName: 'dashboard_creation_requested',
      authenticatedUid: landlordId,
      dashboardUid: landlordId,
      details: {'role': 'landlord'},
    );
    diag.recordEvent(
      eventName: 'auth_gate_branch',
      authenticatedUid: landlordId,
      dashboardUid: landlordId,
      details: {'branch': 'landlord_dashboard'},
    );

    // Instrument custom test repository that simulates all 4 query snapshots
    final liveRepo = _DiagnosticTestDashboardRepository(
      landlordId: landlordId,
      diag: diag,
      simulateStallOnRecentPayments: false,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: RentlyTheme.light,
        home: LandlordDashboardOverview(
          landlordId: landlordId,
          onAddProperty: () {},
          onOpenProperty: (_) {},
          liveRepository: liveRepo,
          financialReportRepository: _StaticReportRepository(),
        ),
      ),
    );

    // Initial pump -> StreamBuilder is waiting for snapshots
    await tester.pump();
    expect(find.text('Loading your property portfolio'), findsOneWidget);

    // Deliver all 4 snapshots
    liveRepo.deliverInitialSnapshots();
    await tester.pumpAndSettle();

    // Verify dashboard rendered
    expect(find.text('Properties'), findsOneWidget);

    // Export trace to disk
    final traceJson = diag.exportJson();
    Directory('../diagnostic_investigation').createSync(recursive: true);
    File('../diagnostic_investigation/successful_trace.json')
        .writeAsStringSync(traceJson);
    diag.saveToFile('diagnostic_investigation/successful_trace.json');
  });

  testWidgets('Generates failing/stuck diagnostic trace when recentPayments query stalls', (
    tester,
  ) async {
    const correlationId = 'run_failing_stuck';
    diag.startRun(correlationId: correlationId);
    const landlordId = 'test_landlord_inv_001';

    // Simulate AuthGate lifecycle
    diag.recordEvent(
      eventName: 'auth_state_received',
      authenticatedUid: landlordId,
      details: {'hasUser': true},
    );
    diag.recordEvent(
      eventName: 'profile_lookup_started',
      authenticatedUid: landlordId,
    );
    diag.recordEvent(
      eventName: 'profile_lookup_completed',
      authenticatedUid: landlordId,
      details: {'exists': true, 'role': 'landlord'},
    );
    diag.recordEvent(
      eventName: 'dashboard_creation_requested',
      authenticatedUid: landlordId,
      dashboardUid: landlordId,
      details: {'role': 'landlord'},
    );
    diag.recordEvent(
      eventName: 'auth_gate_branch',
      authenticatedUid: landlordId,
      dashboardUid: landlordId,
      details: {'branch': 'landlord_dashboard'},
    );

    // Instrument custom test repository with recentPayments STALLED (never delivers snapshot)
    final liveRepo = _DiagnosticTestDashboardRepository(
      landlordId: landlordId,
      diag: diag,
      simulateStallOnRecentPayments: true,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: RentlyTheme.light,
        home: LandlordDashboardOverview(
          landlordId: landlordId,
          onAddProperty: () {},
          onOpenProperty: (_) {},
          liveRepository: liveRepo,
          financialReportRepository: _StaticReportRepository(),
        ),
      ),
    );

    // Initial pump -> StreamBuilder is waiting for snapshots
    await tester.pump();
    expect(find.text('Loading your property portfolio'), findsOneWidget);

    // Deliver snapshots for queries 1, 2, and 3 only (recentPayments stalls)
    liveRepo.deliverInitialSnapshots();
    await tester.pump(const Duration(seconds: 2));

    // UI MUST REMAIN STUCK on loading state
    expect(find.text('Loading your property portfolio'), findsOneWidget);
    expect(find.text('Investigation Villa'), findsNothing);

    // Record timeout stuck event
    diag.recordEvent(
      eventName: 'dashboard_load_timeout_stuck',
      dashboardUid: landlordId,
      details: {
        'elapsedThresholdMs': 2000,
        'state': 'STUCK_ON_LOADING_PORTFOLIO',
        'missingSnapshot': 'recentPayments',
      },
    );

    // Export trace to disk
    final traceJson = diag.exportJson();
    Directory('../diagnostic_investigation').createSync(recursive: true);
    File('../diagnostic_investigation/failing_trace.json')
        .writeAsStringSync(traceJson);
    diag.saveToFile('diagnostic_investigation/failing_trace.json');
  });
}

class _DiagnosticTestDashboardRepository implements LandlordDashboardRepository {
  _DiagnosticTestDashboardRepository({
    required this.landlordId,
    required this.diag,
    required this.simulateStallOnRecentPayments,
  });

  final String landlordId;
  final DashboardDiagnosticsService diag;
  final bool simulateStallOnRecentPayments;

  final StreamController<LandlordDashboardLiveData> _controller =
      StreamController<LandlordDashboardLiveData>.broadcast();

  bool _propertiesReady = false;
  bool _unitsReady = false;
  bool _pendingPaymentsReady = false;
  bool _recentPaymentsReady = false;

  @override
  Stream<LandlordDashboardLiveData> watchOverview(String id) {
    diag.recordEvent(
      eventName: 'repository_watch_overview_called',
      dashboardUid: id,
    );

    diag.recordEvent(
      eventName: 'overview_stream_controller_listen',
      dashboardUid: id,
    );

    // Simulate attaching 4 query listeners
    for (final q in [
      'properties',
      'units',
      'pendingPayments',
      'recentPayments',
    ]) {
      diag.recordEvent(
        eventName: 'subscription_requested',
        dashboardUid: id,
        details: {'queryName': q},
      );
      diag.recordEvent(
        eventName: 'listener_attached',
        dashboardUid: id,
        details: {'queryName': q},
      );
    }

    return _controller.stream;
  }

  void deliverInitialSnapshots() {
    // 1. Properties
    _propertiesReady = true;
    diag.recordEvent(
      eventName: 'first_snapshot_received',
      dashboardUid: landlordId,
      details: {
        'queryName': 'properties',
        'docCount': 1,
        'isFromCache': false,
        'hasPendingWrites': false,
        'elapsedSinceAttachMs': 15,
      },
    );
    _evalPublish();

    // 2. Units
    _unitsReady = true;
    diag.recordEvent(
      eventName: 'first_snapshot_received',
      dashboardUid: landlordId,
      details: {
        'queryName': 'units',
        'docCount': 1,
        'isFromCache': false,
        'hasPendingWrites': false,
        'elapsedSinceAttachMs': 22,
      },
    );
    _evalPublish();

    // 3. Pending Payments
    _pendingPaymentsReady = true;
    diag.recordEvent(
      eventName: 'first_snapshot_received',
      dashboardUid: landlordId,
      details: {
        'queryName': 'pendingPayments',
        'docCount': 0,
        'isFromCache': false,
        'hasPendingWrites': false,
        'elapsedSinceAttachMs': 31,
      },
    );
    _evalPublish();

    // 4. Recent Payments
    if (simulateStallOnRecentPayments) {
      // Intentionally DO NOT emit snapshot for recentPayments!
      return;
    }

    _recentPaymentsReady = true;
    diag.recordEvent(
      eventName: 'first_snapshot_received',
      dashboardUid: landlordId,
      details: {
        'queryName': 'recentPayments',
        'docCount': 0,
        'isFromCache': false,
        'hasPendingWrites': false,
        'elapsedSinceAttachMs': 45,
      },
    );
    _evalPublish();
  }

  void _evalPublish() {
    final allReady = _propertiesReady &&
        _unitsReady &&
        _pendingPaymentsReady &&
        _recentPaymentsReady;

    diag.recordEvent(
      eventName: 'publish_if_ready_evaluated',
      dashboardUid: landlordId,
      details: {
        'isClosed': _controller.isClosed,
        'propertiesReady': _propertiesReady,
        'unitsReady': _unitsReady,
        'pendingPaymentsReady': _pendingPaymentsReady,
        'recentPaymentsReady': _recentPaymentsReady,
        'allReady': allReady,
      },
    );

    if (allReady && !_controller.isClosed) {
      final overview = LandlordDashboardLiveData(
        properties: [
          LandlordDashboardProperty(
            id: 'prop_inv_001',
            name: 'Investigation Villa',
            address: '42 Baker Street',
            joinCode: 'INV420',
            financialRevision: 0,
            data: const {'landlordId': 'test_landlord_inv_001'},
          ),
        ],
        totalUnits: 1,
        occupiedUnits: 0,
        pendingPaymentCount: 0,
        recentPayments: const [],
      );

      diag.recordEvent(
        eventName: 'overview_emitted',
        dashboardUid: landlordId,
        details: {
          'propertiesCount': 1,
          'totalUnits': 1,
          'occupiedUnits': 0,
          'pendingPaymentCount': 0,
          'recentPaymentsCount': 0,
        },
      );
      _controller.add(overview);
    }
  }
}

class _StaticReportRepository implements LandlordFinancialReportRepository {
  @override
  Future<LandlordFinancialReportTotals> loadForProperties({
    required String landlordId,
    required String month,
    required List<String> propertyIds,
  }) async {
    return LandlordFinancialReportTotals.zero;
  }
}
