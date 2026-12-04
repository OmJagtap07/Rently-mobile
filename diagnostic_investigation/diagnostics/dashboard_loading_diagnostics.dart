import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'platform_storage.dart';
import 'platform_storage_io.dart';

class DashboardDiagnosticEvent {
  const DashboardDiagnosticEvent({
    required this.timestamp,
    required this.correlationId,
    required this.eventName,
    required this.elapsedMs,
    this.authenticatedUid,
    this.dashboardUid,
    this.details = const {},
  });

  final String timestamp;
  final String correlationId;
  final String eventName;
  final int elapsedMs;
  final String? authenticatedUid;
  final String? dashboardUid;
  final Map<String, dynamic> details;

  Map<String, dynamic> toJson() {
    return {
      'timestamp': timestamp,
      'correlationId': correlationId,
      'eventName': eventName,
      'elapsedMs': elapsedMs,
      if (authenticatedUid != null) 'authenticatedUid': authenticatedUid,
      if (dashboardUid != null) 'dashboardUid': dashboardUid,
      'details': details,
    };
  }

  factory DashboardDiagnosticEvent.fromJson(Map<String, dynamic> json) {
    return DashboardDiagnosticEvent(
      timestamp: json['timestamp'] as String,
      correlationId: json['correlationId'] as String,
      eventName: json['eventName'] as String,
      elapsedMs: json['elapsedMs'] as int,
      authenticatedUid: json['authenticatedUid'] as String?,
      dashboardUid: json['dashboardUid'] as String?,
      details: (json['details'] as Map<String, dynamic>?) ?? const {},
    );
  }
}

class DashboardDiagnosticsService {
  DashboardDiagnosticsService._() {
    _storage = getDiagnosticStorage();
    _startEpochMs = DateTime.now().millisecondsSinceEpoch;
  }

  static final DashboardDiagnosticsService instance =
      DashboardDiagnosticsService._();

  late final DiagnosticStorage _storage;
  bool enabled = true;
  String _correlationId = 'run_${DateTime.now().millisecondsSinceEpoch}';
  int _startEpochMs = 0;
  final List<DashboardDiagnosticEvent> _events = [];

  // Deduplication state for StreamBuilder renders
  String? _lastStreamBuilderStateKey;

  String get correlationId => _correlationId;
  List<DashboardDiagnosticEvent> get events => List.unmodifiable(_events);

  void startRun({String? correlationId}) {
    _correlationId =
        correlationId ?? 'run_${DateTime.now().millisecondsSinceEpoch}';
    _startEpochMs = DateTime.now().millisecondsSinceEpoch;
    _events.clear();
    _lastStreamBuilderStateKey = null;
    recordEvent(
      eventName: 'run_started',
      details: {'correlationId': _correlationId},
    );
  }

  void recordEvent({
    required String eventName,
    String? authenticatedUid,
    String? dashboardUid,
    Map<String, dynamic>? details,
  }) {
    if (!enabled) return;

    final now = DateTime.now().toUtc();
    final elapsed = now.millisecondsSinceEpoch - _startEpochMs;

    final event = DashboardDiagnosticEvent(
      timestamp: now.toIso8601String(),
      correlationId: _correlationId,
      eventName: eventName,
      elapsedMs: elapsed,
      authenticatedUid: authenticatedUid,
      dashboardUid: dashboardUid,
      details: details ?? const {},
    );

    _events.add(event);

    // Persist synchronously to prevent loss on crash/reload
    _flush();

    if (kDebugMode) {
      debugPrint(
        '[DIAG][$elapsed ms][${event.correlationId}] $eventName '
        'authUID: $authenticatedUid dashUID: $dashboardUid '
        'details: ${jsonEncode(event.details)}',
      );
    }
  }

  /// Records StreamBuilder states while deduplicating repeated rebuilds with identical state
  void recordStreamBuilderState({
    required String dashboardUid,
    required String connectionState,
    required bool hasData,
    required bool hasError,
    String? errorDetails,
    required String renderedBranch,
    String? authenticatedUid,
  }) {
    final stateKey =
        '$dashboardUid|$connectionState|$hasData|$hasError|$renderedBranch';
    if (_lastStreamBuilderStateKey == stateKey) {
      return; // Deduplicate identical build calls
    }
    _lastStreamBuilderStateKey = stateKey;

    recordEvent(
      eventName: 'stream_builder_transition',
      dashboardUid: dashboardUid,
      authenticatedUid: authenticatedUid,
      details: {
        'connectionState': connectionState,
        'hasData': hasData,
        'hasError': hasError,
        if (errorDetails != null) 'error': errorDetails,
        'renderedBranch': renderedBranch,
      },
    );
  }

  void _flush() {
    try {
      final jsonPayload = exportJson();
      _storage.persist(_correlationId, jsonPayload);
    } catch (_) {}
  }

  String exportJson() {
    return const JsonEncoder.withIndent('  ').convert({
      'correlationId': _correlationId,
      'eventCount': _events.length,
      'events': _events.map((e) => e.toJson()).toList(),
    });
  }

  void saveToFile(String path) {
    _storage.exportToFile(path, exportJson());
  }

  void clear() {
    _events.clear();
    _lastStreamBuilderStateKey = null;
  }
}

