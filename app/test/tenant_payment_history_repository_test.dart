import 'package:app/services/tenant_payment_history_repository.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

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
