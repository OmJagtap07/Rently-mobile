import 'dart:typed_data';

import 'package:app/dashboards/landlord/add_property_screen.dart';
import 'package:app/models/property_address.dart';
import 'package:app/services/property_qr_upload_repository.dart';
import 'package:app/services/property_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

class _FakePropertyRepository implements PropertyCreationRepository {
  Map<String, Object?>? createdProperty;

  @override
  Future<String> createProperty({
    required String name,
    required PropertyAddress propertyAddress,
    required String upiId,
    required String upiQrImageUrl,
    required String upiDisplayName,
    required String propertyType,
    required String description,
    required List<String> amenities,
    required List<String> photoUrls,
    String? googleMapsLink,
  }) async {
    createdProperty = {
      'name': name,
      'propertyAddress': propertyAddress,
      'upiId': upiId,
      'upiQrImageUrl': upiQrImageUrl,
      'upiDisplayName': upiDisplayName,
      'propertyType': propertyType,
      'description': description,
      'amenities': amenities,
      'photoUrls': photoUrls,
    };
    return 'property-1';
  }
}

class _FakeImageUploader implements PropertyQrUploadRepository {
  var uploads = 0;

  @override
  Future<String> upload({
    String? propertyId,
    required Uint8List bytes,
    required String format,
    required PropertyQrUploadProgress onProgress,
  }) async {
    uploads++;
    onProgress(bytes.length, bytes.length);
    return 'https://res.cloudinary.com/rently/image/upload/photo-$uploads.png';
  }
}

const _testImageBytes = <int>[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];

void main() {
  testWidgets('saves entered property details and uploaded photo URLs', (
    tester,
  ) async {
    final repository = _FakePropertyRepository();
    final uploader = _FakeImageUploader();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () {
                Navigator.of(context).push<bool>(
                  MaterialPageRoute(
                    builder: (_) => AddPropertyScreen(
                      propertyRepository: repository,
                      imageUploadRepository: uploader,
                      pickPropertyPhotos: (_) async => [
                        XFile.fromData(
                          Uint8List.fromList(_testImageBytes),
                          name: 'home.png',
                        ),
                      ],
                      pickQrImage: () async => XFile.fromData(
                        Uint8List.fromList(_testImageBytes),
                        name: 'qr.png',
                      ),
                    ),
                  ),
                );
              },
              child: const Text('Open Add Property'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open Add Property'));
    await tester.pumpAndSettle();

    expect(find.text('Property Type'), findsOneWidget);
    await tester.tap(find.text('House'));
    await _enter(tester, 'property-name-field', 'Maple House');
    await _enter(tester, 'property-address-field', '12 Lake Road');
    await _enter(tester, 'property-city-field', 'Pune');
    await _enter(tester, 'property-pincode-field', '411001');
    await _enter(tester, 'property-locality-field', 'Koregaon Park');
    await _enter(tester, 'property-state-field', 'Maharashtra');

    await _scrollTo(
      tester,
      find.byKey(const Key('add-property-photos-button')),
    );
    await tester.tap(find.byKey(const Key('add-property-photos-button')));
    await tester.pumpAndSettle();
    await _enter(tester, 'property-description-field', 'Quiet garden home');
    await _scrollTo(tester, find.text('Parking'));
    await tester.tap(find.text('Parking'));
    await _scrollTo(tester, find.byKey(const Key('upload-property-qr-image')));
    await tester.tap(find.byKey(const Key('upload-property-qr-image')));
    await tester.pumpAndSettle();
    await _enter(tester, 'property-upi-id-field', 'owner@okaxis');
    await _enter(tester, 'property-upi-recipient-field', 'Rently Owner');

    await tester.tap(find.byKey(const Key('save-property-button')));
    await tester.pumpAndSettle();

    final saved = repository.createdProperty!;
    expect(saved['name'], 'Maple House');
    expect(saved['propertyType'], 'House');
    expect(saved['description'], 'Quiet garden home');
    expect(saved['amenities'], ['Parking']);
    expect(saved['photoUrls'], [
      'https://res.cloudinary.com/rently/image/upload/photo-1.png',
    ]);
    expect(saved['upiQrImageUrl'], contains('photo-2.png'));
    expect(uploader.uploads, 2);
  });

  testWidgets('shows a validation error when the property name is missing', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: AddPropertyScreen()));
    expect(find.text('Property Type'), findsOneWidget);
    await tester.tap(find.byKey(const Key('save-property-button')));
    await tester.pumpAndSettle();

    expect(find.text('Enter a property name'), findsOneWidget);
  });
}

Future<void> _enter(WidgetTester tester, String key, String value) async {
  final field = find.byKey(Key(key));
  await _scrollTo(tester, field);
  await tester.enterText(field, value);
  tester.testTextInput.hide();
  await tester.pumpAndSettle();
}

Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  final scrollable = find
      .byWidgetPredicate(
        (widget) =>
            widget is Scrollable && widget.axisDirection == AxisDirection.down,
      )
      .first;
  await tester.scrollUntilVisible(finder, 300, scrollable: scrollable);
  final viewport = tester.getRect(scrollable);
  final target = tester.getRect(finder);
  if (target.bottom > viewport.bottom - 8) {
    await tester.drag(
      scrollable,
      Offset(0, -(target.bottom - viewport.bottom + 24)),
    );
    await tester.pumpAndSettle();
  } else if (target.top < viewport.top + 8) {
    await tester.drag(scrollable, Offset(0, target.top - viewport.top + 24));
    await tester.pumpAndSettle();
  }
}
