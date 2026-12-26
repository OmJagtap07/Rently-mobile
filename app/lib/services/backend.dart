import 'package:cloud_functions/cloud_functions.dart';

/// Set with: --dart-define=BACKEND_URL=https://your-app.onrender.com
const String backendUrl = String.fromEnvironment('BACKEND_URL');

extension RentlyBackend on FirebaseFunctions {
  HttpsCallable backendCallable(String name) => backendUrl.isEmpty
      ? httpsCallable(name)
      : httpsCallableFromUrl('$backendUrl/$name');
}
