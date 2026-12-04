import 'dart:convert';
import 'diagnostics/dashboard_loading_diagnostics.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late DashboardDiagnosticsService diag;

  setUp(() {
    diag = DashboardDiagnosticsService.instance;
    diag.clear();
  });

  test('serializes and deserializes diagnostic events with ISO-8601 UTC timestamp', () {
    final event = DashboardDiagnosticEvent(
      timestamp: DateTime.utc(2026, 11, 16, 15, 30, 0, 123).toIso8601String(),
      correlationId: 'test_run_1',
      eventName: 'test_event',
      elapsedMs: 123,
      authenticatedUid: 'auth_uid_1',
      dashboardUid: 'dash_uid_1',
      details: {'key': 'value', 'count': 42},
    );

    final jsonMap = event.toJson();
    expect(jsonMap['correlationId'], 'test_run_1');
    expect(jsonMap['eventName'], 'test_event');
    expect(jsonMap['elapsedMs'], 123);
    expect(jsonMap['authenticatedUid'], 'auth_uid_1');
    expect(jsonMap['dashboardUid'], 'dash_uid_1');
    expect(jsonMap['details'], {'key': 'value', 'count': 42});
    expect(jsonMap['timestamp'], contains('2026-11-16T15:30:00.123'));

    final restored = DashboardDiagnosticEvent.fromJson(jsonMap);
    expect(restored.correlationId, event.correlationId);
    expect(restored.eventName, event.eventName);
    expect(restored.elapsedMs, event.elapsedMs);
    expect(restored.authenticatedUid, event.authenticatedUid);
    expect(restored.dashboardUid, event.dashboardUid);
    expect(restored.details, event.details);
  });

  test('maintains consistent correlation ID and chronological order across events', () {
    diag.startRun(correlationId: 'controlled_test_run');
    expect(diag.correlationId, 'controlled_test_run');

    diag.recordEvent(
      eventName: 'auth_state_received',
      authenticatedUid: 'user_123',
    );
    diag.recordEvent(
      eventName: 'profile_lookup_completed',
      authenticatedUid: 'user_123',
      details: {'role': 'landlord'},
    );

    expect(diag.events.length, 3); // run_started + 2 events
    expect(diag.events[0].eventName, 'run_started');
    expect(diag.events[1].eventName, 'auth_state_received');
    expect(diag.events[2].eventName, 'profile_lookup_completed');

    for (final e in diag.events) {
      expect(e.correlationId, 'controlled_test_run');
    }
  });

  test('associates authenticatedUid and dashboardUid accurately', () {
    diag.startRun(correlationId: 'uid_test');
    diag.recordEvent(
      eventName: 'dashboard_created',
      authenticatedUid: 'auth_abc',
      dashboardUid: 'dash_xyz',
    );

    final event = diag.events.last;
    expect(event.authenticatedUid, 'auth_abc');
    expect(event.dashboardUid, 'dash_xyz');
  });

  test('deduplicates repeated identical StreamBuilder states while capturing state transitions', () {
    diag.startRun(correlationId: 'dedup_test');

    // First call: loading
    diag.recordStreamBuilderState(
      dashboardUid: 'dash_1',
      connectionState: 'waiting',
      hasData: false,
      hasError: false,
      renderedBranch: 'loading_state',
    );

    // Repeated builds with same state (e.g. Flutter re-layout)
    diag.recordStreamBuilderState(
      dashboardUid: 'dash_1',
      connectionState: 'waiting',
      hasData: false,
      hasError: false,
      renderedBranch: 'loading_state',
    );
    diag.recordStreamBuilderState(
      dashboardUid: 'dash_1',
      connectionState: 'waiting',
      hasData: false,
      hasError: false,
      renderedBranch: 'loading_state',
    );

    // Only 1 stream_builder_transition event should be recorded (plus run_started)
    final transitions1 = diag.events
        .where((e) => e.eventName == 'stream_builder_transition')
        .toList();
    expect(transitions1.length, 1);

    // State transition to active / loaded
    diag.recordStreamBuilderState(
      dashboardUid: 'dash_1',
      connectionState: 'active',
      hasData: true,
      hasError: false,
      renderedBranch: 'dashboard_loaded',
    );

    final transitions2 = diag.events
        .where((e) => e.eventName == 'stream_builder_transition')
        .toList();
    expect(transitions2.length, 2);
    expect(transitions2.last.details['renderedBranch'], 'dashboard_loaded');
  });

  test('exports valid JSON payload with all recorded events', () {
    diag.startRun(correlationId: 'export_test');
    diag.recordEvent(
      eventName: 'test_event',
      details: {'item': 'sample'},
    );

    final jsonStr = diag.exportJson();
    final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;
    expect(decoded['correlationId'], 'export_test');
    expect(decoded['eventCount'], 2);
    expect((decoded['events'] as List).length, 2);
  });
}

