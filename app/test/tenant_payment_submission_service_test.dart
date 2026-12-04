import 'dart:convert';
import 'dart:typed_data';

import 'package:app/dashboards/tenant/tenant_billing_screen.dart';
import 'package:app/services/tenant_billing_repository.dart';
import 'package:app/services/monthly_billing_repository.dart';
import 'package:app/services/tenant_payment_submission_service.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_auth_platform_interface/firebase_auth_platform_interface.dart'
    as auth_platform;
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/firebase_core_platform_interface.dart'
    as core_platform;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

late _TestFirebaseAuthPlatform _authPlatform;

class CapturingHttpClient extends http.BaseClient {
  CapturingHttpClient({
    this.statusCode = 200,
    this.responseBody = '{"success":true,"uploadIntentId":"intent-1"}',
  });

  final int statusCode;
  final String responseBody;
  http.BaseRequest? request;
  Uint8List? uploadedBytes;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    this.request = request;
    uploadedBytes = await request.finalize().toBytes();
    return http.StreamedResponse(
      Stream.value(utf8.encode(responseBody)),
      statusCode,
    );
  }
}

class MemoryPaymentAttemptStorage implements TenantPaymentAttemptStorage {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    Firebase.delegatePackingProperty = _TestFirebasePlatform();
    await Firebase.initializeApp(
      options: const FirebaseOptions(
        apiKey: 'test-api-key',
        appId: '1:123456789:web:test',
        messagingSenderId: '123456789',
        projectId: 'rently-tenant-payment-test',
      ),
    );
    _authPlatform = _TestFirebaseAuthPlatform(appInstance: Firebase.app());
    auth_platform.FirebaseAuthPlatform.instance = _authPlatform;
  });

  setUp(() {
    _authPlatform.currentUser = null;
  });

  test('default service UID matches the Firebase Auth state stream', () async {
    _authPlatform.currentUser = _testUser('authenticated-tenant');
    final service = FirebaseTenantPaymentSubmissionService();

    expect(service.authenticatedTenantId, 'authenticated-tenant');
    expect(
      await service.authenticatedUserChanges.first,
      'authenticated-tenant',
    );
  });

  test('uses the injected FirebaseAuth instance when provided', () {
    _authPlatform.currentUser = _testUser('injected-auth-tenant');
    final service = FirebaseTenantPaymentSubmissionService(
      auth: FirebaseAuth.instance,
    );

    expect(service.authenticatedTenantId, 'injected-auth-tenant');
  });

  test('uses an injected UID provider before Firebase Auth', () {
    _authPlatform.currentUser = _testUser('firebase-tenant');
    final service = FirebaseTenantPaymentSubmissionService(
      uidProvider: () => 'injected-tenant',
    );

    expect(service.authenticatedTenantId, 'injected-tenant');
  });

  test('emits a null auth UID and blocks operations when signed out', () async {
    final service = FirebaseTenantPaymentSubmissionService();
    var callableInvoked = false;

    expect(await service.authenticatedUserChanges.first, isNull);
    expect(
      () => service.authenticatedTenantId,
      throwsA(isA<PaymentAttemptStorageException>()),
    );
    await expectLater(
      service.submitPayment(
        expectedTenantId: 'tenant-1',
        rentChargeId: 'bill-1',
        uploadIntentId: 'intent-1',
        transactionRef: 'ABC123',
        idempotencyKey: 'key-1',
      ),
      throwsA(isA<PaymentAttemptStorageException>()),
    );
    expect(callableInvoked, isFalse);

    final guardedService = FirebaseTenantPaymentSubmissionService(
      submitCallable: (_) async {
        callableInvoked = true;
        return {
          'success': true,
          'paymentId': 'payment-1',
          'status': 'pending_verification',
        };
      },
    );
    await expectLater(
      guardedService.submitPayment(
        expectedTenantId: 'tenant-1',
        rentChargeId: 'bill-1',
        uploadIntentId: 'intent-1',
        transactionRef: 'ABC123',
        idempotencyKey: 'key-1',
      ),
      throwsA(isA<PaymentAttemptStorageException>()),
    );
    expect(callableInvoked, isFalse);
  });

  testWidgets(
    'default payment service verifies bill status for the authenticated tenant',
    (tester) async {
      _authPlatform.currentUser = _testUser('authenticated-tenant');
      final bill = TenantRentBill(
        id: 'bill-1',
        billingMonth: '2026-11',
        lineItems: const [
          BillingLineItem(type: 'rent', label: 'Rent', amount: 10000),
        ],
        subtotal: 10000,
        lateFineTotal: 0,
        adjustmentTotal: 0,
        total: 10000,
        dueDate: '2026-11-10',
        status: 'finalized',
      );
      String? fetchedAsTenant;
      final repository = FirestoreTenantBillingRepository(
        watchDocuments: (_) => Stream.value(const []),
        getDocument: (tenantId, billId) async {
          fetchedAsTenant = tenantId;
          expect(billId, 'bill-1');
          return {
            'tenantId': tenantId,
            'leaseId': 'lease-1',
            'billingMonth': '2026-11',
            'lineItems': [
              {'type': 'rent', 'label': 'Rent', 'amount': 10000},
            ],
            'subtotal': 10000,
            'lateFineTotal': 0,
            'adjustmentTotal': 0,
            'total': 10000,
            'dueDate': '2026-11-10',
            'status': 'due',
          };
        },
      );

      await tester.pumpWidget(
        MaterialApp(
          home: TenantBillDetailsScreen(
            bill: bill,
            billingRepository: repository,
            paymentService: FirebaseTenantPaymentSubmissionService(
              attemptStorage: MemoryPaymentAttemptStorage(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(fetchedAsTenant, 'authenticated-tenant');
      expect(find.text('Due'), findsOneWidget);
      expect(find.text('Sign in again to verify this bill.'), findsNothing);
    },
  );

  test('validates trimmed UTRs at the 6 and 30 character boundaries', () {
    expect(validateUtrReference('  abc123  '), isNull);
    expect(validateUtrReference('A' * 30), isNull);
    expect(validateUtrReference('A' * 5), isNotNull);
    expect(validateUtrReference('A' * 31), isNotNull);
    expect(validateUtrReference('ABC-123'), isNotNull);
    expect(validateUtrReference('ABC 123'), isNotNull);
    expect(validateUtrReference(''), isNotNull);
  });

  test('detects supported image signatures and rejects other formats', () {
    expect(
      detectPaymentProofFormat(Uint8List.fromList([0xff, 0xd8, 0xff, 0x00])),
      'jpeg',
    );
    expect(
      detectPaymentProofFormat(
        Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
      ),
      'png',
    );
    expect(
      detectPaymentProofFormat(Uint8List.fromList('RIFF0000WEBP'.codeUnits)),
      'webp',
    );
    expect(
      detectPaymentProofFormat(Uint8List.fromList('GIF89a'.codeUnits)),
      isNull,
    );
    expect(maxPaymentProofBytes, 5000000);
  });

  test('matches the callable and raw HTTPS upload endpoint contract', () async {
    final uploadedBytes = Uint8List.fromList([0x89, 0x50, 0x4e, 0x47]);
    final client = CapturingHttpClient();
    Map<String, dynamic>? callablePayload;
    final service = FirebaseTenantPaymentSubmissionService(
      httpClient: client,
      prepareCallable: (payload) async {
        callablePayload = payload;
        return {
          'uploadIntentId': 'intent-1',
          'uploadUrl': 'https://functions.example.test/uploadPaymentProof',
          'uploadToken': 'opaque-upload-token',
        };
      },
    );

    final permission = await service.prepareProofUpload(
      rentChargeId: 'bill-1',
      idempotencyKey: 'd75a980b-182b-4b1e-aed4-81cba8a454a2',
      format: 'png',
      bytes: uploadedBytes.length,
    );
    expect(callablePayload, {
      'rentChargeId': 'bill-1',
      'idempotencyKey': 'd75a980b-182b-4b1e-aed4-81cba8a454a2',
      'recipientNameConfirmed': true,
      'format': 'png',
      'bytes': uploadedBytes.length,
    });

    final progress = <(int, int)>[];
    await service.uploadProof(
      permission: permission,
      bytes: uploadedBytes,
      format: 'png',
      onProgress: (sent, total) => progress.add((sent, total)),
    );
    expect(client.request?.url, permission.uploadUrl);
    expect(
      client.request?.headers['Authorization'],
      'Bearer opaque-upload-token',
    );
    expect(client.request?.headers['Content-Type'], 'image/png');
    expect(client.uploadedBytes, uploadedBytes);
    expect(progress.first, (0, uploadedBytes.length));
    expect(progress.last, (uploadedBytes.length, uploadedBytes.length));
  });

  test('rejects a non-HTTPS upload endpoint outside local emulators', () async {
    final service = FirebaseTenantPaymentSubmissionService(
      prepareCallable: (_) async => {
        'uploadIntentId': 'intent-1',
        'uploadUrl': 'http://upload.example.test/proof',
        'uploadToken': 'opaque-upload-token',
      },
    );

    await expectLater(
      service.prepareProofUpload(
        rentChargeId: 'bill-1',
        idempotencyKey: 'd75a980b-182b-4b1e-aed4-81cba8a454a2',
        format: 'png',
        bytes: 42,
      ),
      throwsA(isA<PaymentUploadException>()),
    );
  });

  test('calls createUpiPayment with the exact backend payload', () async {
    Map<String, dynamic>? callablePayload;
    final service = FirebaseTenantPaymentSubmissionService(
      uidProvider: () => 'tenant-1',
      submitCallable: (payload) async {
        callablePayload = payload;
        return {
          'success': true,
          'paymentId': 'payment-1',
          'status': 'pending_verification',
        };
      },
    );

    final result = await service.submitPayment(
      expectedTenantId: 'tenant-1',
      rentChargeId: 'bill-1',
      uploadIntentId: 'a' * 64,
      transactionRef: ' ABC123 ',
      idempotencyKey: 'd75a980b-182b-4b1e-aed4-81cba8a454a2',
    );

    expect(callablePayload, {
      'rentChargeId': 'bill-1',
      'uploadIntentId': 'a' * 64,
      'transactionRef': 'ABC123',
      'idempotencyKey': 'd75a980b-182b-4b1e-aed4-81cba8a454a2',
    });
    expect(result.paymentId, 'payment-1');
    expect(result.status, 'pending_verification');
  });

  test(
    'recovers the same attempt only for the matching tenant and bill',
    () async {
      final storage = MemoryPaymentAttemptStorage();
      var tenantId = 'tenant-1';
      final firstService = FirebaseTenantPaymentSubmissionService(
        uidProvider: () => tenantId,
        attemptStorage: storage,
      );

      final saved = await firstService.saveSubmissionAttempt(
        rentChargeId: 'bill-1',
        uploadIntentId: 'intent-1',
        transactionRef: ' abc123 ',
        idempotencyKey: 'key-1',
        state: PaymentSubmissionAttemptState.uncertain,
        expectedTenantId: 'tenant-1',
      );

      final reopenedService = FirebaseTenantPaymentSubmissionService(
        uidProvider: () => tenantId,
        attemptStorage: storage,
      );
      final restored = await reopenedService.loadSubmissionAttempt('bill-1');
      expect(restored?.tenantId, saved.tenantId);
      expect(restored?.rentChargeId, saved.rentChargeId);
      expect(restored?.uploadIntentId, saved.uploadIntentId);
      expect(restored?.idempotencyKey, saved.idempotencyKey);
      expect(restored?.transactionRef, 'ABC123');
      expect(restored?.state, PaymentSubmissionAttemptState.uncertain);
      expect(
        await reopenedService.loadSubmissionAttempt('another-bill'),
        isNull,
      );

      tenantId = 'tenant-2';
      expect(await reopenedService.loadSubmissionAttempt('bill-1'), isNull);
      await expectLater(
        firstService.saveSubmissionAttempt(
          expectedTenantId: 'tenant-1',
          rentChargeId: 'bill-1',
          uploadIntentId: 'intent-2',
          transactionRef: 'XYZ789',
          idempotencyKey: 'key-2',
          state: PaymentSubmissionAttemptState.proofUploaded,
        ),
        throwsA(isA<PaymentAttemptStorageException>()),
      );
    },
  );

  test('clearing an attempt cannot delete another tenant attempt', () async {
    final storage = MemoryPaymentAttemptStorage();
    var tenantId = 'tenant-1';
    final service = FirebaseTenantPaymentSubmissionService(
      uidProvider: () => tenantId,
      attemptStorage: storage,
    );
    await service.saveSubmissionAttempt(
      expectedTenantId: 'tenant-1',
      rentChargeId: 'bill-1',
      uploadIntentId: 'intent-1',
      transactionRef: 'ABC123',
      idempotencyKey: 'key-1',
      state: PaymentSubmissionAttemptState.proofUploaded,
    );

    tenantId = 'tenant-2';
    await service.saveSubmissionAttempt(
      expectedTenantId: 'tenant-2',
      rentChargeId: 'bill-1',
      uploadIntentId: 'intent-2',
      transactionRef: 'XYZ789',
      idempotencyKey: 'key-2',
      state: PaymentSubmissionAttemptState.proofUploaded,
    );

    await expectLater(
      service.clearSubmissionAttempt(
        expectedTenantId: 'tenant-1',
        rentChargeId: 'bill-1',
      ),
      throwsA(isA<PaymentAttemptStorageException>()),
    );
    expect(
      (await service.loadSubmissionAttempt('bill-1'))?.uploadIntentId,
      'intent-2',
    );

    tenantId = 'tenant-1';
    expect(
      (await service.loadSubmissionAttempt('bill-1'))?.uploadIntentId,
      'intent-1',
    );
  });

  test('maps callable submission errors to actionable states', () async {
    final cases = [
      (
        code: 'failed-precondition',
        message: 'The payment proof upload intent is expired or unavailable.',
        failure: PaymentSubmissionFailure.expiredUploadIntent,
      ),
      (
        code: 'already-exists',
        message:
            'This UTR/reference has already been used for this rent charge.',
        failure: PaymentSubmissionFailure.duplicateUtr,
      ),
      (
        code: 'failed-precondition',
        message: 'Only a due or overdue rent charge can accept payment.',
        failure: PaymentSubmissionFailure.billIneligible,
      ),
      (
        code: 'unavailable',
        message: 'Network unavailable.',
        failure: PaymentSubmissionFailure.network,
      ),
    ];

    for (final testCase in cases) {
      final service = FirebaseTenantPaymentSubmissionService(
        uidProvider: () => 'tenant-1',
        submitCallable: (_) async => throw FirebaseFunctionsException(
          code: testCase.code,
          message: testCase.message,
        ),
      );

      await expectLater(
        service.submitPayment(
          expectedTenantId: 'tenant-1',
          rentChargeId: 'bill-1',
          uploadIntentId: 'a' * 64,
          transactionRef: 'ABC123',
          idempotencyKey: 'd75a980b-182b-4b1e-aed4-81cba8a454a2',
        ),
        throwsA(
          isA<PaymentSubmissionException>().having(
            (error) => error.failure,
            'failure',
            testCase.failure,
          ),
        ),
      );
    }
  });
}

auth_platform.UserPlatform _testUser(String uid) => _TestUserPlatform(
  _authPlatform,
  auth_platform.InternalUserDetails(
    userInfo: auth_platform.InternalUserInfo(
      uid: uid,
      isAnonymous: false,
      isEmailVerified: true,
    ),
    providerData: const [],
  ),
);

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
    if (options == null) throw ArgumentError.notNull('options');
    return _app = core_platform.FirebaseAppPlatform(
      name ?? core_platform.defaultFirebaseAppName,
      options,
    );
  }
}

class _TestFirebaseAuthPlatform extends auth_platform.FirebaseAuthPlatform {
  _TestFirebaseAuthPlatform({required super.appInstance});

  auth_platform.UserPlatform? _user;

  @override
  auth_platform.FirebaseAuthPlatform delegateFor({required FirebaseApp app}) =>
      this;

  @override
  auth_platform.FirebaseAuthPlatform setInitialValues({
    auth_platform.InternalUserDetails? currentUser,
    String? languageCode,
  }) {
    if (currentUser != null) {
      _user = _TestUserPlatform(this, currentUser);
    }
    return this;
  }

  @override
  auth_platform.UserPlatform? get currentUser => _user;

  @override
  set currentUser(auth_platform.UserPlatform? user) => _user = user;

  @override
  Stream<auth_platform.UserPlatform?> authStateChanges() async* {
    yield currentUser;
  }
}

class _TestUserPlatform extends auth_platform.UserPlatform {
  _TestUserPlatform(
    auth_platform.FirebaseAuthPlatform auth,
    auth_platform.InternalUserDetails details,
  ) : super(auth, _TestMultiFactorPlatform(auth), details);
}

class _TestMultiFactorPlatform extends auth_platform.MultiFactorPlatform {
  _TestMultiFactorPlatform(super.auth);
}
