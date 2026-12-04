import 'dart:convert';
import 'dart:typed_data';

import 'package:app/services/property_qr_upload_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final pngBytes = Uint8List.fromList([
    0x89,
    0x50,
    0x4e,
    0x47,
    0x0d,
    0x0a,
    0x1a,
    0x0a,
    0,
    0,
    0,
    0,
  ]);
  const imageUrl =
      'https://res.cloudinary.com/demo/image/upload/v123/property-qr.png';

  test(
    'prepares an owner-scoped upload and reports transfer progress',
    () async {
      final progress = <int>[];
      final client = MockClient((request) async {
        expect(request.url, Uri.parse('https://functions.example/uploadQr'));
        expect(request.headers['Authorization'], 'Bearer short-lived-token');
        expect(request.headers['Content-Type'], 'image/png');
        expect((request as http.Request).bodyBytes, pngBytes);
        return http.Response(
          jsonEncode({'success': true, 'secureUrl': imageUrl}),
          200,
        );
      });
      final repository = FirebasePropertyQrUploadRepository(
        httpClient: client,
        prepareCallable: (payload) async {
          expect(payload, {
            'format': 'png',
            'bytes': pngBytes.length,
            'propertyId': 'property-1',
          });
          return {
            'uploadUrl': 'https://functions.example/uploadQr',
            'uploadToken': 'short-lived-token',
          };
        },
      );

      final uploadedUrl = await repository.upload(
        propertyId: 'property-1',
        bytes: pngBytes,
        format: 'png',
        onProgress: (sent, total) => progress.add(sent),
      );

      expect(uploadedUrl, imageUrl);
      expect(progress, [0, pngBytes.length]);
    },
  );

  test('rejects non-image bytes before requesting upload permission', () async {
    var prepared = false;
    final repository = FirebasePropertyQrUploadRepository(
      httpClient: MockClient((_) async => http.Response('', 200)),
      prepareCallable: (_) async {
        prepared = true;
        return const {};
      },
    );

    await expectLater(
      repository.upload(
        bytes: Uint8List.fromList([1, 2, 3]),
        format: 'png',
        onProgress: (_, __) {},
      ),
      throwsA(isA<PropertyQrUploadException>()),
    );
    expect(prepared, isFalse);
  });

  test('surfaces an upload endpoint failure message', () async {
    final repository = FirebasePropertyQrUploadRepository(
      httpClient: MockClient(
        (_) async =>
            http.Response(jsonEncode({'error': 'Cloudinary offline'}), 502),
      ),
      prepareCallable: (_) async => {
        'uploadUrl': 'https://functions.example/uploadQr',
        'uploadToken': 'short-lived-token',
      },
    );

    await expectLater(
      repository.upload(bytes: pngBytes, format: 'png', onProgress: (_, __) {}),
      throwsA(
        isA<PropertyQrUploadException>().having(
          (error) => error.message,
          'message',
          'Cloudinary offline',
        ),
      ),
    );
  });

  test('rejects a successful response with a non-Cloudinary URL', () async {
    final repository = FirebasePropertyQrUploadRepository(
      httpClient: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'success': true,
            'secureUrl': 'https://example.com/qr.png',
          }),
          200,
        ),
      ),
      prepareCallable: (_) async => {
        'uploadUrl': 'https://functions.example/uploadQr',
        'uploadToken': 'short-lived-token',
      },
    );

    await expectLater(
      repository.upload(bytes: pngBytes, format: 'png', onProgress: (_, __) {}),
      throwsA(isA<PropertyQrUploadException>()),
    );
  });
}
