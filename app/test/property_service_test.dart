import 'package:app/services/monthly_billing_repository.dart';
import 'package:app/models/property_address.dart';
import 'package:app/services/property_service.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_firestore_platform_interface/cloud_firestore_platform_interface.dart'
    as firestore_platform;
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/firebase_core_platform_interface.dart'
    as core_platform;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

late _RecordingFirestorePlatform firestore;
late _RecordingFunctions _functions;

const _functionsCallChannelName =
    'dev.flutter.pigeon.cloud_functions_platform_interface.CloudFunctionsHostApi.call';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final firebasePlatform = _TestFirebasePlatform();
    Firebase.delegatePackingProperty = firebasePlatform;
    await Firebase.initializeApp(
      options: const FirebaseOptions(
        apiKey: 'test-api-key',
        appId: '1:123456789:web:test',
        messagingSenderId: '123456789',
        projectId: 'rently-service-test',
      ),
    );
    firestore = _RecordingFirestorePlatform(appInstance: Firebase.app());
    firestore_platform.FirebaseFirestorePlatform.instance = firestore;
    _functions = _RecordingFunctions();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(_functionsCallChannelName, (message) async {
          final request = const StandardMessageCodec().decodeMessage(message);
          final response = await _functions.handleCall(request);
          return const StandardMessageCodec().encodeMessage(response);
        });
  });

  setUp(() {
    firestore.documents.clear();
    firestore.operations.clear();
    firestore.documentWrites.clear();
    _functions.calls.clear();
    _functions.error = null;
  });

  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(_functionsCallChannelName, null);
  });

  group('PropertyService property UPI configuration', () {
    test('accepts and stores uppercase HTTPS with other URL parts preserved', () async {
      final service = _service();
      const inputUrl =
          'HTTPS://Images.Example.com:8443/qr.png?size=large&format=png#preview';

      final propertyId = await service.createProperty(
        name: 'Example Property',
        propertyAddress: const PropertyAddress(
          streetAddress: '1 Example Road',
          locality: 'Central',
          city: 'Bengaluru',
          state: 'Karnataka',
          pinCode: '560001',
        ),
        upiId: 'owner@bank',
        upiQrImageUrl: inputUrl,
        upiDisplayName: 'Property Owner',
      );

      expect(propertyId, 'generated-id');
      expect(firestore.operations, ['set:properties/generated-id']);
      final savedProperty =
          firestore.documentWrites['properties/generated-id']!;
      expect(
        savedProperty['address'],
        '1 Example Road, Central, Bengaluru, Karnataka, 560001',
      );
      expect(savedProperty['streetAddress'], '1 Example Road');
      expect(savedProperty['locality'], 'Central');
      expect(savedProperty['city'], 'Bengaluru');
      expect(savedProperty['state'], 'Karnataka');
      expect(savedProperty['pinCode'], '560001');
      expect(savedProperty['joinCode'], hasLength(8));
      expect(
        savedProperty['upiQrImageUrl'],
        'https://Images.Example.com:8443/qr.png?size=large&format=png#preview',
      );
      expect(savedProperty['financialRevision'], 0);
    });

    test('rejects invalid structured address before writing', () async {
      await expectLater(
        _service().createProperty(
          name: 'Example Property',
          propertyAddress: const PropertyAddress(
            streetAddress: '1 Example Road',
            locality: 'Central',
            city: 'Bengaluru',
            state: 'Karnataka',
            pinCode: '56001',
          ),
          upiId: 'owner@bank',
          upiQrImageUrl: 'https://images.example.com/qr.png',
          upiDisplayName: 'Property Owner',
        ),
        throwsA(isA<ArgumentError>()),
      );
      expect(firestore.operations, isEmpty);
    });
  });

  group('PropertyService.saveDraft callable', () {
    test('sends validated draft fields and expected timestamp', () async {
      _functions.response = {'rentChargeId': 'lease-1_2026-11'};

      final id = await _service().saveDraft(
        lease: _lease,
        billingMonth: '2026-11',
        lineItems: _editedItems,
        expectedUpdatedAt: Timestamp(10, 123),
      );

      expect(id, 'lease-1_2026-11');
      expect(_functions.calls, hasLength(1));
      expect(_functions.calls.single.name, 'saveRentChargeDraft');
      expect(_functions.calls.single.data, {
        'leaseId': 'lease-1',
        'billingMonth': '2026-11',
        'lineItems': [
          {'type': 'rent', 'label': 'Rent', 'amount': 1250},
        ],
        'expectedUpdatedAt': {'seconds': 10, 'nanoseconds': 123},
      });
      expect(firestore.operations, isEmpty);
    });

    test(
      'sends null expectedUpdatedAt for an idempotent create retry',
      () async {
        _functions.response = {'rentChargeId': 'lease-1_2026-11'};

        await _service().saveDraft(
          lease: _lease,
          billingMonth: '2026-11',
          lineItems: _editedItems,
          expectedUpdatedAt: null,
        );

        expect(_functions.calls.single.data['expectedUpdatedAt'], isNull);
      },
    );

    test('reports stale draft conflicts clearly', () async {
      _functions.error = FirebaseFunctionsException(
        code: 'failed-precondition',
        message: 'This draft changed since it was opened.',
      );

      await expectLater(
        _service().saveDraft(
          lease: _lease,
          billingMonth: '2026-11',
          lineItems: _editedItems,
          expectedUpdatedAt: Timestamp(10, 0),
        ),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('Reload it before saving'),
          ),
        ),
      );
    });

    test('reports permission failures clearly', () async {
      _functions.error = FirebaseFunctionsException(
        code: 'permission-denied',
        message: 'Not authorized.',
      );

      await expectLater(
        _service().saveDraft(
          lease: _lease,
          billingMonth: '2026-11',
          lineItems: _editedItems,
          expectedUpdatedAt: null,
        ),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('not authorized'),
          ),
        ),
      );
    });
  });
}

final _lease = BillingLease(
  id: 'lease-1',
  tenantId: 'tenant-1',
  landlordId: 'landlord-1',
  propertyId: 'property-1',
  unitId: 'unit-1',
  tenantName: 'Tenant',
  propertyName: 'Property',
  roomNumber: '1',
  currentBaseRent: 1000,
);

final _editedItems = const [
  BillingLineItem(type: 'rent', label: 'Rent', amount: 1250),
];

PropertyService _service() => _TestPropertyService();

class _TestPropertyService extends PropertyService {
  @override
  String? get currentUid => 'landlord-1';
}

class _TestFirebasePlatform extends core_platform.FirebasePlatform {
  core_platform.FirebaseAppPlatform? _app;

  @override
  List<core_platform.FirebaseAppPlatform> get apps =>
      _app == null ? const [] : [_app!];

  @override
  core_platform.FirebaseAppPlatform app([
    String name = core_platform.defaultFirebaseAppName,
  ]) {
    final app = _app;
    if (app == null || app.name != name) {
      throw StateError('Firebase app $name has not been initialized.');
    }
    return app;
  }

  @override
  Future<core_platform.FirebaseAppPlatform> initializeApp({
    String? name,
    FirebaseOptions? options,
  }) async {
    final resolvedOptions = options;
    if (resolvedOptions == null) {
      throw ArgumentError.notNull('options');
    }
    return _app = core_platform.FirebaseAppPlatform(
      name ?? core_platform.defaultFirebaseAppName,
      resolvedOptions,
    );
  }
}

class _CallableCall {
  const _CallableCall(this.name, this.data);

  final String name;
  final Map<String, dynamic> data;
}

class _RecordingFunctions {
  final List<_CallableCall> calls = [];
  Object? response = {'rentChargeId': 'lease-1_2026-11'};
  FirebaseFunctionsException? error;

  Future<Object?> handleCall(Object? message) async {
    final request = (message as List<Object?>).single as Map;
    final requestData = Map<String, dynamic>.from(request['parameters'] as Map);
    calls.add(_CallableCall(request['functionName'] as String, requestData));

    final error = this.error;
    if (error != null) {
      return [
        error.code,
        error.message,
        {'code': error.code, 'message': error.message},
      ];
    }
    return [response];
  }
}

class _RecordingFirestorePlatform
    extends firestore_platform.FirebaseFirestorePlatform {
  _RecordingFirestorePlatform({required super.appInstance});

  final Map<String, Map<String, dynamic>> documents = {};
  final Map<String, Map<String, dynamic>> documentWrites = {};
  final List<String> operations = [];
  _RecordingTransactionPlatform? transaction;

  @override
  firestore_platform.FirebaseFirestorePlatform delegateFor({
    required FirebaseApp app,
    required String databaseId,
  }) => this;

  @override
  firestore_platform.CollectionReferencePlatform collection(
    String collectionPath,
  ) => _TestCollectionReference(this, collectionPath);

  @override
  firestore_platform.DocumentReferencePlatform doc(String documentPath) =>
      _TestDocumentReference(this, documentPath);

  @override
  Future<T?> runTransaction<T>(
    firestore_platform.TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) async {
    final recordingTransaction = _RecordingTransactionPlatform(
      firestore: this,
      documents: documents,
      operations: operations,
    );
    transaction = recordingTransaction;
    return transactionHandler(recordingTransaction);
  }
}

class _TestCollectionReference
    extends firestore_platform.CollectionReferencePlatform {
  _TestCollectionReference(super.firestore, super.path);

  @override
  firestore_platform.DocumentReferencePlatform doc([String? path]) =>
      _TestDocumentReference(
        firestore,
        path == null ? '${this.path}/generated-id' : '${this.path}/$path',
      );
}

class _TestDocumentReference
    extends firestore_platform.DocumentReferencePlatform {
  _TestDocumentReference(super.firestore, super.path);

  @override
  Future<void> set(
    Map<String, dynamic> data, [
    firestore_platform.SetOptions? options,
  ]) async {
    firestore.operations.add('set:$path');
    firestore.documentWrites[path] = data;
  }
}

class _RecordingTransactionPlatform
    extends firestore_platform.TransactionPlatform {
  _RecordingTransactionPlatform({
    required this.firestore,
    required this.documents,
    required this.operations,
  });

  final _RecordingFirestorePlatform firestore;
  final Map<String, Map<String, dynamic>> documents;
  final List<String> operations;
  final List<Map<firestore_platform.FieldPath, dynamic>> writes = [];
  final List<String> writePaths = [];
  bool _hasWritten = false;

  @override
  List<firestore_platform.InternalTransactionCommand> get commands => [];

  @override
  Future<firestore_platform.DocumentSnapshotPlatform> get(String path) async {
    if (_hasWritten) {
      throw StateError('Firestore transaction read occurred after a write.');
    }
    operations.add('read:$path');
    return firestore_platform.DocumentSnapshotPlatform(
      firestore,
      path,
      documents[path],
      firestore_platform.InternalSnapshotMetadata(
        hasPendingWrites: false,
        isFromCache: false,
      ),
    );
  }

  @override
  firestore_platform.TransactionPlatform update(
    String path,
    Map<firestore_platform.FieldPath, dynamic> data,
  ) {
    _hasWritten = true;
    operations.add('write:$path');
    writePaths.add(path);
    writes.add(data);
    return this;
  }

  @override
  firestore_platform.TransactionPlatform set(
    String path,
    Map<String, dynamic> data, [
    firestore_platform.SetOptions? options,
  ]) {
    _hasWritten = true;
    operations.add('write:$path');
    writePaths.add(path);
    writes.add({});
    return this;
  }

  @override
  firestore_platform.TransactionPlatform delete(String path) =>
      throw UnsupportedError('Unexpected transaction delete on $path.');
}
