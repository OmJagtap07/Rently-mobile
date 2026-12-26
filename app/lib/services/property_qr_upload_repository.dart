import 'backend.dart';

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:http/http.dart' as http;

const maxPropertyQrImageBytes = 5000000;

typedef PropertyQrUploadProgress = void Function(int sentBytes, int totalBytes);
typedef PropertyQrUploadPrepareCallable = Future<Map<String, dynamic>> Function(
  Map<String, dynamic> payload,
);

abstract interface class PropertyQrUploadRepository {
  Future<String> upload({
    String? propertyId,
    required Uint8List bytes,
    required String format,
    required PropertyQrUploadProgress onProgress,
  });
}

class PropertyQrUploadException implements Exception {
  const PropertyQrUploadException(this.message);

  final String message;

  @override
  String toString() => message;
}

String? propertyQrImageFormat(Uint8List bytes) {
  if (bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4e &&
      bytes[3] == 0x47 &&
      bytes[4] == 0x0d &&
      bytes[5] == 0x0a &&
      bytes[6] == 0x1a &&
      bytes[7] == 0x0a) {
    return 'png';
  }
  if (bytes.length >= 3 &&
      bytes[0] == 0xff &&
      bytes[1] == 0xd8 &&
      bytes[2] == 0xff) {
    return 'jpg';
  }
  if (bytes.length >= 12 &&
      String.fromCharCodes(bytes.sublist(0, 4)) == 'RIFF' &&
      String.fromCharCodes(bytes.sublist(8, 12)) == 'WEBP') {
    return 'webp';
  }
  return null;
}

class FirebasePropertyQrUploadRepository implements PropertyQrUploadRepository {
  FirebasePropertyQrUploadRepository({
    FirebaseFunctions? functions,
    http.Client? httpClient,
    PropertyQrUploadPrepareCallable? prepareCallable,
  }) : _functions = functions,
       _httpClient = httpClient ?? http.Client(),
       _prepareCallable = prepareCallable;

  final FirebaseFunctions? _functions;
  final http.Client _httpClient;
  final PropertyQrUploadPrepareCallable? _prepareCallable;

  @override
  Future<String> upload({
    String? propertyId,
    required Uint8List bytes,
    required String format,
    required PropertyQrUploadProgress onProgress,
  }) async {
    if (bytes.isEmpty || bytes.length > maxPropertyQrImageBytes) {
      throw const PropertyQrUploadException(
        'Choose an image no larger than 5 MB.',
      );
    }
    final actualFormat = propertyQrImageFormat(bytes);
    final normalizedFormat = format.toLowerCase();
    if (actualFormat == null ||
        (actualFormat != normalizedFormat &&
            !(actualFormat == 'jpg' && normalizedFormat == 'jpeg')) ||
        !const {'jpg', 'jpeg', 'png', 'webp'}.contains(normalizedFormat)) {
      throw const PropertyQrUploadException(
        'Choose a valid JPG, PNG, or WebP image.',
      );
    }
    final mimeType = switch (normalizedFormat) {
      'jpg' || 'jpeg' => 'image/jpeg',
      'png' => 'image/png',
      'webp' => 'image/webp',
      _ => throw const PropertyQrUploadException(
        'Choose a valid JPG, PNG, or WebP image.',
      ),
    };

    late final Map<String, dynamic> permissionData;
    try {
      final payload = <String, dynamic>{
        'format': actualFormat,
        'bytes': bytes.length,
        ...?propertyId == null ? null : {'propertyId': propertyId},
      };
      final prepare = _prepareCallable;
      if (prepare != null) {
        permissionData = await prepare(payload);
      } else {
        final response = await (_functions ?? FirebaseFunctions.instance)
            .backendCallable('preparePropertyQrImageUpload')
            .call<Map<String, dynamic>>(payload);
        permissionData = response.data;
      }
    } on FirebaseFunctionsException catch (error) {
      if (error.code == 'unavailable') {
        throw const PropertyQrUploadException(
          'Could not reach Firebase Functions. Keep the Firebase emulators '
          'running and, on a physical phone, run '
          '`adb reverse tcp:5001 tcp:5001` before retrying.',
        );
      }
      final message = error.message?.trim();
      throw PropertyQrUploadException(
        'Could not prepare the QR image upload (${error.code})'
        '${message == null || message.isEmpty ? '.' : ': $message'}',
      );
    }

    final uploadUrl = permissionData['uploadUrl'];
    final token = permissionData['uploadToken'];
    final uri = uploadUrl is String ? Uri.tryParse(uploadUrl) : null;
    if (uri == null ||
        !_isSecureUploadUri(uri) ||
        token is! String ||
        token.isEmpty ||
        token.length > 2048) {
      throw const PropertyQrUploadException(
        'The upload service returned an invalid permission.',
      );
    }

    final request = http.StreamedRequest('POST', uri)
      ..contentLength = bytes.length
      ..headers.addAll({
        'Authorization': 'Bearer $token',
        'Content-Type': mimeType,
      });
    final responseFuture = _httpClient.send(request);
    onProgress(0, bytes.length);
    const chunkSize = 32 * 1024;
    for (var offset = 0; offset < bytes.length; offset += chunkSize) {
      final end = min(offset + chunkSize, bytes.length);
      request.sink.add(bytes.sublist(offset, end));
      onProgress(end, bytes.length);
    }
    await request.sink.close();

    late final http.StreamedResponse response;
    try {
      response = await responseFuture;
    } on http.ClientException {
      throw const PropertyQrUploadException(
        'Could not connect to the image service. Check your connection and '
        'retry.',
      );
    }
    final body = await response.stream.bytesToString();
    final decoded = _decodeResponse(body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw PropertyQrUploadException(_responseError(decoded));
    }
    final secureUrl = decoded['secureUrl'];
    final secureUri = secureUrl is String ? Uri.tryParse(secureUrl) : null;
    if (decoded['success'] != true ||
        secureUri == null ||
        secureUri.scheme != 'https' ||
        secureUri.host != 'res.cloudinary.com' ||
        !secureUri.path.contains('/image/upload/')) {
      throw const PropertyQrUploadException(
        'The uploaded QR image could not be verified. Please retry.',
      );
    }
    return secureUri.toString();
  }

  bool _isSecureUploadUri(Uri uri) {
    if (uri.userInfo.isNotEmpty || uri.fragment.isNotEmpty) return false;
    if (uri.scheme == 'https' && uri.host.isNotEmpty) return true;
    return uri.scheme == 'http' &&
        const {'localhost', '127.0.0.1', '10.0.2.2'}.contains(uri.host);
  }

  Map<String, dynamic> _decodeResponse(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) return decoded;
    } on FormatException {
      return const {};
    }
    return const {};
  }

  String _responseError(Map<String, dynamic> response) {
    final error = response['error'];
    if (error is String && error.trim().isNotEmpty) return error.trim();
    return 'QR image upload failed. Check your connection and retry.';
  }
}
