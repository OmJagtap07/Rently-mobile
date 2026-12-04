import 'platform_storage_io.dart'
    if (dart.library.html) 'platform_storage_web.dart';

abstract class DiagnosticStorageInterface {
  void persist(String correlationId, String jsonPayload);
  String? retrieve(String correlationId);
  void exportToFile(String path, String jsonPayload);
}

DiagnosticStorage getDiagnosticStorage() => getPlatformStorage();

