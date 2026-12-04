// ignore: avoid_web_libraries_in_flutter
import 'dart:html' as html;
import 'dart:js_util' as js_util;

import 'platform_storage_io.dart';

class WebDiagnosticStorage implements DiagnosticStorage {
  @override
  void persist(String correlationId, String jsonPayload) {
    try {
      html.window.localStorage['rently_diag_$correlationId'] = jsonPayload;
      html.window.localStorage['rently_diag_latest'] = correlationId;
    } catch (_) {}
  }

  @override
  String? retrieve(String correlationId) {
    try {
      return html.window.localStorage['rently_diag_$correlationId'];
    } catch (_) {
      return null;
    }
  }

  @override
  void exportToFile(String path, String jsonPayload) {
    try {
      // In web, trigger browser download or store in localStorage
      html.window.localStorage['rently_diag_export_$path'] = jsonPayload;
    } catch (_) {}
  }
}

DiagnosticStorage getPlatformStorage() {
  final storage = WebDiagnosticStorage();
  try {
    js_util.setProperty(
      html.window,
      'rentlyExportDiagnostics',
      (String? correlationId) {
        final id = correlationId ?? html.window.localStorage['rently_diag_latest'];
        if (id == null) return 'No diagnostics found';
        return html.window.localStorage['rently_diag_$id'] ?? 'Run $id not found';
      },
    );
  } catch (_) {}
  return storage;
}

