import 'dart:async';
import 'dart:typed_data';

import 'package:app/services/property_qr_upload_repository.dart';
import 'package:app/widgets/property_qr_image_upload_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

void main() {
  final imageBytes = Uint8List.fromList([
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
  const uploadedUrl =
      'https://res.cloudinary.com/demo/image/upload/v123/property-qr.png';

  testWidgets('previews the selected QR and shows upload progress', (
    tester,
  ) async {
    final repository = _FakePropertyQrUploadRepository();
    final upload = Completer<String>();
    repository.nextResult = upload.future;
    String? savedUrl;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PropertyQrImageUploadField(
            imageUrl: null,
            repository: repository,
            pickImage: () async => XFile.fromData(
              imageBytes,
              name: 'qr.png',
              mimeType: 'image/png',
            ),
            onChanged: (url) => savedUrl = url,
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('upload-property-qr-image')));
    await tester.pump();
    expect(find.byKey(const Key('property-qr-local-preview')), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.textContaining('Uploading QR image'), findsOneWidget);

    upload.complete(uploadedUrl);
    await tester.pumpAndSettle();
    expect(savedUrl, uploadedUrl);
    expect(repository.uploadCount, 1);
  });

  testWidgets('shows failure and offers a retry', (tester) async {
    final repository = _FakePropertyQrUploadRepository()
      ..nextError = const PropertyQrUploadException('Cloudinary offline');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PropertyQrImageUploadField(
            imageUrl: null,
            repository: repository,
            pickImage: () async => XFile.fromData(
              imageBytes,
              name: 'qr.png',
              mimeType: 'image/png',
            ),
            onChanged: (_) {},
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('upload-property-qr-image')));
    await tester.pumpAndSettle();
    expect(
      find.text('Could not upload QR image: Cloudinary offline'),
      findsOneWidget,
    );
    expect(find.text('Retry Upload'), findsOneWidget);

    repository
      ..nextError = null
      ..nextResult = Future.value(uploadedUrl);
    await tester.tap(find.byKey(const Key('upload-property-qr-image')));
    await tester.pumpAndSettle();
    expect(repository.uploadCount, 2);
  });

  testWidgets('replaces and removes an existing QR image', (tester) async {
    final repository = _FakePropertyQrUploadRepository()
      ..nextResult = Future.value(uploadedUrl);
    String? savedUrl = 'https://res.cloudinary.com/demo/image/upload/old.png';

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) => Scaffold(
            body: PropertyQrImageUploadField(
              imageUrl: savedUrl,
              repository: repository,
              pickImage: () async => XFile.fromData(
                imageBytes,
                name: 'replacement.png',
                mimeType: 'image/png',
              ),
              onChanged: (url) => setState(() => savedUrl = url),
            ),
          ),
        ),
      ),
    );

    expect(find.text('Replace QR Image'), findsOneWidget);
    await tester.tap(find.byKey(const Key('upload-property-qr-image')));
    await tester.pumpAndSettle();
    expect(savedUrl, uploadedUrl);

    await tester.tap(find.byKey(const Key('remove-property-qr-image')));
    await tester.pumpAndSettle();
    expect(savedUrl, isNull);
    expect(
      find.text('Upload a QR image so tenants can scan to pay.'),
      findsOneWidget,
    );
  });
}

class _FakePropertyQrUploadRepository implements PropertyQrUploadRepository {
  int uploadCount = 0;
  Object? nextError;
  Future<String>? nextResult;

  @override
  Future<String> upload({
    String? propertyId,
    required Uint8List bytes,
    required String format,
    required PropertyQrUploadProgress onProgress,
  }) async {
    uploadCount++;
    expect(format, 'png');
    onProgress(1, bytes.length);
    final error = nextError;
    if (error != null) throw error;
    return nextResult ?? 'https://res.cloudinary.com/demo/image/upload/qr.png';
  }
}
