import 'package:app/services/tenant_payment_history_repository.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_auth_platform_interface/firebase_auth_platform_interface.dart'
    as auth_platform;
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/firebase_core_platform_interface.dart'
    as core_platform;
import 'package:flutter_test/flutter_test.dart';

late _TestFirebaseAuthPlatform _authPlatform;

Map<String, dynamic> payment({
  required String tenantId,
  required String rentChargeId,
  String? leaseId,
  required String status,
  required DateTime submittedAt,
  DateTime? reviewedAt,
  String transactionRef = 'ABC123',
  String? rejectionReason,
  String? rejectionExplanation,
  String? proofUrl,
  String? cleanupStatus,
}) {
  final data = <String, dynamic>{
    'tenantId': tenantId,
    'rentChargeId': rentChargeId,
    'leaseId': leaseId ?? rentChargeId.split('_').first,
    'amountDue': 12345,
    'status': status,
    'submittedAt': Timestamp.fromDate(submittedAt),
    'transactionRef': transactionRef,
  };
  if (reviewedAt != null) {
    data['reviewedAt'] = Timestamp.fromDate(reviewedAt);
  }
  if (rejectionReason != null) data['rejectionReason'] = rejectionReason;
  if (rejectionExplanation != null) {
    data['rejectionExplanation'] = rejectionExplanation;
  }
  if (proofUrl != null) {
    data['proof'] = {
      'provider': 'cloudinary',
      'resourceType': 'image',
      'secureUrl': proofUrl,
    };
  }
  if (cleanupStatus != null) {
    data['proofCleanup'] = {'status': cleanupStatus};
  }
  return data;
}

Map<String, dynamic> rentCharge(String tenantId, String billingMonth) => {
  'tenantId': tenantId,
  'billingMonth': billingMonth,
  'status': 'paid',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    Firebase.delegatePackingProperty = _TestFirebasePlatform();
    await Firebase.initializeApp(
      options: const FirebaseOptions(
        apiKey: 'test-api-key',
        appId: '1:123456789:web:test',
        messagingSenderId: '123456789',
        projectId: 'rently-payment-history-test',
      ),
    );
    _authPlatform = _TestFirebaseAuthPlatform(appInstance: Firebase.app());
    auth_platform.FirebaseAuthPlatform.instance = _authPlatform;
  });

  setUp(() {
    _authPlatform.currentUser = null;
  });

  test('default repository resolves the signed-in Firebase singleton UID',
      () async {
    _authPlatform.currentUser = _testUser('tenant-default');
    String? queriedTenant;
    final repository = FirestoreTenantPaymentHistoryRepository(
      watchDocuments: (tenantId) {
        queriedTenant = tenantId;
        return Stream.value(const []);
      },
    );

    expect(await repository.watchTenantPayments().first, isEmpty);
    expect(queriedTenant, 'tenant-default');
  });

  test('signed-out default repository does not issue a payment query', () async {
    var queryStarted = false;
    final repository = FirestoreTenantPaymentHistoryRepository(
      watchDocuments: (_) {
        queryStarted = true;
        return Stream.value(const []);
      },
    );

    await expectLater(
      repository.watchTenantPayments(),
      emitsError(isA<StateError>().having(
        (error) => error.message,
        'message',
        'User is not authenticated.',
      )),
    );
    expect(queryStarted, isFalse);
  });

  test('injected FirebaseAuth and UID provider precedence is preserved',
      () async {
    _authPlatform.currentUser = _testUser('tenant-singleton');
    final authRepository = FirestoreTenantPaymentHistoryRepository(
      auth: FirebaseAuth.instance,
      watchDocuments: (tenantId) {
        expect(tenantId, 'tenant-singleton');
        return Stream.value(const []);
      },
    );
    expect(await authRepository.watchTenantPayments().first, isEmpty);

    String? providerTenant;
    final providerRepository = FirestoreTenantPaymentHistoryRepository(
      uidProvider: () => 'tenant-provider',
      watchDocuments: (tenantId) {
        providerTenant = tenantId;
        return Stream.value(const []);
      },
    );
    expect(await providerRepository.watchTenantPayments().first, isEmpty);
    expect(providerTenant, 'tenant-provider');
  });
  test(
    'loads active and ended-lease attempts scoped to the authenticated tenant',
    () async {
      String? queriedTenant;
      final lookedUpCharges = <String>[];
      final submittedAt = DateTime.utc(2026, 3, 5, 12);
      final repository = FirestoreTenantPaymentHistoryRepository(
        uidProvider: () => 'tenant-42',
        watchDocuments: (tenantId) {
          queriedTenant = tenantId;
          return Stream.value([
            MapEntry(
              'ended-payment',
              payment(
                tenantId: tenantId,
                rentChargeId: 'ended-lease_2026-03',
                status: 'rejected',
                submittedAt: submittedAt,
                rejectionReason: 'Incorrect UTR/reference number',
              ),
            ),
            MapEntry(
              'active-payment',
              payment(
                tenantId: tenantId,
                rentChargeId: 'active-lease_2026-04',
                status: 'pending_verification',
                submittedAt: submittedAt.add(const Duration(days: 1)),
              ),
            ),
          ]);
        },
        getRentCharge: (tenantId, rentChargeId) async {
          lookedUpCharges.add(rentChargeId);
          final billingMonth = rentChargeId.endsWith('2026-03')
              ? '2026-03'
              : '2026-04';
          return rentCharge(tenantId, billingMonth);
        },
      );

      final entries = await repository.watchTenantPayments().first;

      expect(queriedTenant, 'tenant-42');
      expect(entries.map((entry) => entry.paymentId), [
        'active-payment',
        'ended-payment',
      ]);
      expect(entries.last.billingMonth, '2026-03');
      expect(lookedUpCharges, contains('ended-lease_2026-03'));
      expect(lookedUpCharges, isNot(contains('other-lease_2026-03')));
    },
  );

  test('sorts attempts by submission time descending', () async {
    final repository = FirestoreTenantPaymentHistoryRepository(
      uidProvider: () => 'tenant-42',
      watchDocuments: (_) => Stream.value([
        MapEntry(
          'older',
          payment(
            tenantId: 'tenant-42',
            rentChargeId: 'lease_2026-01',
            status: 'verified',
            submittedAt: DateTime.utc(2026, 1, 1),
          ),
        ),
        MapEntry(
          'newer',
          payment(
            tenantId: 'tenant-42',
            rentChargeId: 'lease_2026-02',
            status: 'verified',
            submittedAt: DateTime.utc(2026, 2, 1),
          ),
        ),
      ]),
      getRentCharge: (tenantId, _) async => rentCharge(tenantId, '2026-02'),
    );

    final entries = await repository.watchTenantPayments().first;

    expect(entries.map((entry) => entry.paymentId), ['newer', 'older']);
  });

  test('refuses any payment record belonging to a different tenant', () async {
    final repository = FirestoreTenantPaymentHistoryRepository(
      uidProvider: () => 'tenant-42',
      watchDocuments: (_) => Stream.value([
        MapEntry(
          'foreign-payment',
          payment(
            tenantId: 'tenant-other',
            rentChargeId: 'other-lease_2026-03',
            status: 'verified',
            submittedAt: DateTime.utc(2026, 3, 5),
          ),
        ),
      ]),
      getRentCharge: (_, _) async => fail('Must not fetch a foreign bill'),
    );

    await expectLater(
      repository.watchTenantPayments(),
      emitsError(isA<FormatException>()),
    );
  });

  test('parses all schema fields and hides deleted or invalid proof URLs', () {
    final submittedAt = DateTime.utc(2026, 3, 5, 12);
    final reviewedAt = DateTime.utc(2026, 3, 6, 9);
    final rejected = TenantPaymentHistoryEntry.fromRecords(
      paymentId: 'rejected',
      tenantId: 'tenant-42',
      payment: payment(
        tenantId: 'tenant-42',
        rentChargeId: 'lease_2026-03',
        status: 'rejected',
        submittedAt: submittedAt,
        reviewedAt: reviewedAt,
        rejectionReason: 'Other',
        rejectionExplanation: 'Please upload a clearer receipt.',
        proofUrl: 'https://res.cloudinary.com/demo/image/upload/proof.jpg',
      ),
      rentCharge: rentCharge('tenant-42', '2026-03'),
    );
    final pending = TenantPaymentHistoryEntry.fromRecords(
      paymentId: 'pending',
      tenantId: 'tenant-42',
      payment: payment(
        tenantId: 'tenant-42',
        rentChargeId: 'lease_2026-03',
        status: 'pending_verification',
        submittedAt: submittedAt,
      ),
      rentCharge: rentCharge('tenant-42', '2026-03'),
    );
    final deletedProof = TenantPaymentHistoryEntry.fromRecords(
      paymentId: 'deleted-proof',
      tenantId: 'tenant-42',
      payment: payment(
        tenantId: 'tenant-42',
        rentChargeId: 'lease_2026-03',
        status: 'rejected',
        submittedAt: submittedAt,
        rejectionReason: 'Old or previously used screenshot',
        proofUrl: 'https://res.cloudinary.com/demo/image/upload/proof.jpg',
        cleanupStatus: 'deleted',
      ),
      rentCharge: rentCharge('tenant-42', '2026-03'),
    );
    final unsafeProof = TenantPaymentHistoryEntry.fromRecords(
      paymentId: 'unsafe-proof',
      tenantId: 'tenant-42',
      payment: payment(
        tenantId: 'tenant-42',
        rentChargeId: 'lease_2026-03',
        status: 'verified',
        submittedAt: submittedAt,
        proofUrl: 'https://example.com/image.jpg',
      ),
      rentCharge: rentCharge('tenant-42', '2026-03'),
    );

    expect(rejected.amountPaise, 12345);
    expect(rejected.reviewedAt?.isAtSameMomentAs(reviewedAt), isTrue);
    expect(rejected.rejectionReason, 'Other');
    expect(rejected.rejectionExplanation, 'Please upload a clearer receipt.');
    expect(rejected.proofUrl, startsWith('https://res.cloudinary.com/'));
    expect(pending.reviewedAt, isNull);
    expect(deletedProof.proofUrl, isNull);
    expect(unsafeProof.proofUrl, isNull);
  });

  test('rejects unknown payment statuses and mismatched linked ownership', () {
    final data = payment(
      tenantId: 'tenant-42',
      rentChargeId: 'lease_2026-03',
      status: 'failed',
      submittedAt: DateTime.utc(2026, 3, 5),
    );
    expect(
      () => TenantPaymentHistoryEntry.fromRecords(
        paymentId: 'invalid-status',
        tenantId: 'tenant-42',
        payment: data,
        rentCharge: rentCharge('tenant-42', '2026-03'),
      ),
      throwsFormatException,
    );
    expect(
      () => TenantPaymentHistoryEntry.fromRecords(
        paymentId: 'foreign-bill',
        tenantId: 'tenant-42',
        payment: payment(
          tenantId: 'tenant-42',
          rentChargeId: 'lease_2026-03',
          status: 'verified',
          submittedAt: DateTime.utc(2026, 3, 5),
        ),
        rentCharge: rentCharge('tenant-other', '2026-03'),
      ),
      throwsFormatException,
    );
  });

  test('requires authentication before querying payment history', () async {
    final repository = FirestoreTenantPaymentHistoryRepository(
      uidProvider: () => null,
      watchDocuments: (_) => fail('Should not query without authentication'),
    );

    await expectLater(
      repository.watchTenantPayments(),
      emitsError(isA<StateError>()),
    );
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
      ));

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
