import 'package:app/services/landlord_payment_history_repository.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> payment({
  String landlordId = 'landlord-1',
  String tenantId = 'tenant-1',
  String propertyId = 'property-1',
  String unitId = 'unit-1',
  String leaseId = 'lease-1',
  String rentChargeId = 'bill-1',
  String status = 'pending_verification',
  DateTime? submittedAt,
  DateTime? reviewedAt,
  String? rejectionReason,
  String? rejectionExplanation,
  String? proofUrl,
  String? proofCleanupStatus,
}) {
  final data = <String, dynamic>{
    'landlordId': landlordId,
    'tenantId': tenantId,
    'propertyId': propertyId,
    'unitId': unitId,
    'leaseId': leaseId,
    'rentChargeId': rentChargeId,
    'status': status,
    'amountDue': 125000,
    'submittedAt': Timestamp.fromDate(
      submittedAt ?? DateTime.utc(2026, 11, 13, 10),
    ),
    'transactionRef': 'UTR123',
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
  if (proofCleanupStatus != null) {
    data['proofCleanup'] = {'status': proofCleanupStatus};
  }
  return data;
}

Map<String, dynamic> lease({
  String tenantId = 'tenant-1',
  String landlordId = 'landlord-1',
  String propertyId = 'property-1',
  String unitId = 'unit-1',
  String status = 'active',
  String tenantName = 'Tenant One',
  String propertyName = 'Maple House',
  String roomNumber = 'Room 2',
}) => {
  'tenantId': tenantId,
  'landlordId': landlordId,
  'propertyId': propertyId,
  'unitId': unitId,
  'status': status,
  'tenantName': tenantName,
  'propertyName': propertyName,
  'roomNumber': roomNumber,
};

Map<String, dynamic> rentCharge({
  String tenantId = 'tenant-1',
  String landlordId = 'landlord-1',
  String propertyId = 'property-1',
  String unitId = 'unit-1',
  String leaseId = 'lease-1',
  String billingMonth = '2026-11',
}) => {
  'tenantId': tenantId,
  'landlordId': landlordId,
  'propertyId': propertyId,
  'unitId': unitId,
  'leaseId': leaseId,
  'billingMonth': billingMonth,
};

Map<String, dynamic> property({
  String landlordId = 'landlord-1',
  String name = 'Maple House',
}) => {'landlordId': landlordId, 'name': name};

Map<String, dynamic> unit({
  String landlordId = 'landlord-1',
  String propertyId = 'property-1',
  String roomNumber = 'Current Room',
  String currentLeaseId = 'lease-newer',
}) => {
  'landlordId': landlordId,
  'propertyId': propertyId,
  'roomNumber': roomNumber,
  'status': 'occupied',
  'currentLeaseId': currentLeaseId,
};

void main() {
  test('scopes the stream to the landlord and includes all statuses', () async {
    String? queriedLandlord;
    final repository = FirebaseLandlordPaymentHistoryRepository(
      uidProvider: () => 'landlord-1',
      roleProvider: () async => 'landlord',
      watchDocuments: (landlordId) {
        queriedLandlord = landlordId;
        return Stream.value([
          MapEntry(
            'pending',
            payment(status: 'pending_verification', leaseId: 'active-lease'),
          ),
          MapEntry(
            'verified',
            payment(status: 'verified', leaseId: 'ended-lease'),
          ),
          MapEntry(
            'rejected',
            payment(
              status: 'rejected',
              leaseId: 'ended-lease',
              rejectionReason: 'Incorrect UTR/reference number',
            ),
          ),
        ]);
      },
      getDocument: (collection, id) async {
        if (collection == 'leases') {
          return lease(status: id == 'ended-lease' ? 'ended' : 'active');
        }
        if (collection == 'rentCharges') return rentCharge();
        if (collection == 'properties') return property();
        if (collection == 'units') return unit();
        return null;
      },
    );

    final entries = await repository.watchPayments().first;

    expect(queriedLandlord, 'landlord-1');
    expect(entries.map((entry) => entry.status).toSet(), {
      'pending_verification',
      'verified',
      'rejected',
    });
    expect(
      entries.where((entry) => entry.leaseStatus == 'ended'),
      hasLength(2),
    );
  });

  test('sorts records by submittedAt descending', () async {
    final repository = FirebaseLandlordPaymentHistoryRepository(
      uidProvider: () => 'landlord-1',
      roleProvider: () async => 'landlord',
      watchDocuments: (_) => Stream.value([
        MapEntry('older', payment(submittedAt: DateTime.utc(2026, 10, 1))),
        MapEntry('newer', payment(submittedAt: DateTime.utc(2026, 11, 1))),
      ]),
      getDocument: (collection, _) async => switch (collection) {
        'leases' => lease(),
        'rentCharges' => rentCharge(),
        'properties' => property(),
        'units' => unit(),
        _ => null,
      },
    );

    final entries = await repository.watchPayments().first;

    expect(entries.map((entry) => entry.paymentId), ['newer', 'older']);
  });

  test('does not expose a payment returned for another landlord', () async {
    final repository = FirebaseLandlordPaymentHistoryRepository(
      uidProvider: () => 'landlord-1',
      roleProvider: () async => 'landlord',
      watchDocuments: (_) => Stream.value([
        MapEntry('foreign', payment(landlordId: 'landlord-2')),
      ]),
      getDocument: (_, _) async => fail('Must not read linked foreign data'),
    );

    await expectLater(
      repository.watchPayments(),
      emitsError(isA<FormatException>()),
    );
  });

  test('requires an authenticated landlord role', () async {
    final repository = FirebaseLandlordPaymentHistoryRepository(
      uidProvider: () => 'landlord-1',
      roleProvider: () async => 'tenant',
      watchDocuments: (_) => fail('Must not query as a tenant'),
    );

    await expectLater(
      repository.watchPayments(),
      emitsError(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          'Only landlords can view payment history.',
        ),
      ),
    );
  });

  test(
    'requires an authenticated user even when the role claim is landlord',
    () async {
      final repository = FirebaseLandlordPaymentHistoryRepository(
        uidProvider: () => null,
        roleProvider: () async => 'landlord',
        watchDocuments: (_) =>
            fail('Must not query without an authenticated UID'),
      );

      await expectLater(
        repository.watchPayments(),
        emitsError(isA<StateError>()),
      );
    },
  );

  test(
    'uses lease snapshots for ended leases and ignores current occupancy',
    () {
      final entry = LandlordPaymentHistoryEntry.fromRecords(
        paymentId: 'historical',
        landlordId: 'landlord-1',
        payment: payment(status: 'verified'),
        lease: lease(status: 'ended', roomNumber: 'Room 2'),
        rentCharge: rentCharge(),
        property: property(),
        unit: unit(roomNumber: 'Room 9', currentLeaseId: 'newer-lease'),
      );

      expect(entry.leaseStatus, 'ended');
      expect(entry.tenantName, 'Tenant One');
      expect(entry.propertyName, 'Maple House');
      expect(entry.unitLabel, 'Room 2');
    },
  );

  test('hides details from linked records with mismatched ownership', () {
    final entry = LandlordPaymentHistoryEntry.fromRecords(
      paymentId: 'inconsistent',
      landlordId: 'landlord-1',
      payment: payment(),
      lease: lease(tenantId: 'another-tenant'),
      rentCharge: rentCharge(landlordId: 'landlord-2'),
      property: property(landlordId: 'landlord-2'),
      unit: unit(propertyId: 'another-property'),
    );

    expect(entry.tenantName, 'Tenant details unavailable');
    expect(entry.propertyName, 'Property details unavailable');
    expect(entry.unitLabel, 'Unit details unavailable');
    expect(entry.billingMonth, isNull);
  });

  test('uses safe fallbacks when historical linked records are missing', () {
    final entry = LandlordPaymentHistoryEntry.fromRecords(
      paymentId: 'missing-links',
      landlordId: 'landlord-1',
      payment: payment(proofCleanupStatus: 'deleted'),
    );

    expect(entry.tenantName, 'Tenant details unavailable');
    expect(entry.propertyName, 'Property details unavailable');
    expect(entry.unitLabel, 'Unit details unavailable');
    expect(entry.billingMonth, isNull);
    expect(entry.proofUrl, isNull);
  });

  test(
    'degrades gracefully when individual linked documents are unavailable',
    () async {
      final repository = FirebaseLandlordPaymentHistoryRepository(
        uidProvider: () => 'landlord-1',
        roleProvider: () async => 'landlord',
        watchDocuments: (_) => Stream.value([MapEntry('payment-1', payment())]),
        getDocument: (collection, _) async => switch (collection) {
          'leases' => null,
          'rentCharges' => rentCharge(),
          'properties' => property(),
          'units' => null,
          _ => null,
        },
      );

      final entry = (await repository.watchPayments().first).single;

      expect(entry.tenantName, 'Tenant details unavailable');
      expect(entry.propertyName, 'Maple House');
      expect(entry.unitLabel, 'Unit details unavailable');
      expect(entry.billingMonth, '2026-11');
    },
  );

  test('parses review and rejection fields and filters unsafe proof URLs', () {
    final reviewedAt = DateTime.utc(2026, 11, 14);
    final entry = LandlordPaymentHistoryEntry.fromRecords(
      paymentId: 'rejected',
      landlordId: 'landlord-1',
      payment: payment(
        status: 'rejected',
        reviewedAt: reviewedAt,
        rejectionReason: 'Other',
        rejectionExplanation: 'The screenshot is not readable.',
        proofUrl: 'https://res.cloudinary.com/demo/image/upload/proof.jpg',
      ),
      lease: lease(status: 'ended'),
      rentCharge: rentCharge(),
      property: property(),
      unit: unit(),
    );

    expect(entry.reviewedAt?.isAtSameMomentAs(reviewedAt), isTrue);
    expect(entry.rejectionReason, 'Other');
    expect(entry.rejectionExplanation, 'The screenshot is not readable.');
    expect(entry.proofUrl, startsWith('https://res.cloudinary.com/'));

    final unsafe = LandlordPaymentHistoryEntry.fromRecords(
      paymentId: 'unsafe',
      landlordId: 'landlord-1',
      payment: payment(proofUrl: 'https://example.com/image.jpg'),
    );
    expect(unsafe.proofUrl, isNull);
  });

  test('rejects unsupported payment statuses and mismatched landlord ID', () {
    expect(
      () => LandlordPaymentHistoryEntry.fromRecords(
        paymentId: 'failed',
        landlordId: 'landlord-1',
        payment: payment(status: 'failed'),
      ),
      throwsFormatException,
    );
    expect(
      () => LandlordPaymentHistoryEntry.fromRecords(
        paymentId: 'foreign',
        landlordId: 'landlord-1',
        payment: payment(landlordId: 'landlord-2'),
      ),
      throwsFormatException,
    );
  });
}
