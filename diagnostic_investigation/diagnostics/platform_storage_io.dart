// Conditional platform storage stub
import 'dart:io';

abstract class DiagnosticStorage {
  void persist(String correlationId, String jsonPayload);
  String? retrieve(String correlationId);
  void exportToFile(String path, String jsonPayload);
}

class PlatformDiagnosticStorage implements DiagnosticStorage {
  @override
  void persist(String correlationId, String jsonPayload) {
    // In VM / tests, write to diagnostic_investigation or temp
    try {
      final dir = Directory('diagnostic_investigation');
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }
      File('diagnostic_investigation/run_$correlationId.json')
          .writeAsStringSync(jsonPayload);
    } catch (_) {}
  }

  @override
  String? retrieve(String correlationId) {
    try {
      final file = File('diagnostic_investigation/run_$correlationId.json');
      if (file.existsSync()) {
        return file.readAsStringSync();
      }
    } catch (_) {}
    return null;
  }

  @override
  void exportToFile(String path, String jsonPayload) {
    try {
      final file = File(path);
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(jsonPayload);
    } catch (_) {}
  }
}

DiagnosticStorage getPlatformStorage() => PlatformDiagnosticStorage();

