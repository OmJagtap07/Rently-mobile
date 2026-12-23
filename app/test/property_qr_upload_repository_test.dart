import 'dart:typed_data';

import 'package:app/services/property_qr_upload_repository.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('explains how to restore an unreachable Functions emulator', () async {
    final repository = FirebasePropertyQrUploadRepository(
      prepareCallable: (_) async {
        throw FirebaseFunctionsException(
          code: 'unavailable',
          message: 'Connection refused',
        );
      },
    );

    await expectLater(
      repository.upload(
        bytes: Uint8List.fromList([
          0x89,
          0x50,
          0x4e,
          0x47,
          0x0d,
          0x0a,
          0x1a,
          0x0a,
        ]),
        format: 'png',
        onProgress: (_, _) {},
      ),
      throwsA(
        isA<PropertyQrUploadException>().having(
          (error) => error.message,
          'message',
          allOf(
            contains('Keep the Firebase emulators running'),
            contains('adb reverse tcp:5001 tcp:5001'),
          ),
        ),
      ),
    );
  });

  test('preserves useful Functions permission errors', () async {
    final repository = FirebasePropertyQrUploadRepository(
      prepareCallable: (_) async {
        throw FirebaseFunctionsException(
          code: 'permission-denied',
          message: 'Only landlords can upload a property QR image.',
        );
      },
    );

    await expectLater(
      repository.upload(
        bytes: Uint8List.fromList([
          0x89,
          0x50,
          0x4e,
          0x47,
          0x0d,
          0x0a,
          0x1a,
          0x0a,
        ]),
        format: 'png',
        onProgress: (_, _) {},
      ),
      throwsA(
        isA<PropertyQrUploadException>().having(
          (error) => error.message,
          'message',
          contains('permission-denied'),
        ),
      ),
    );
  });
}
