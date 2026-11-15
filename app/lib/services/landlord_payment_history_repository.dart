import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

const landlordPaymentHistoryStatuses = {
  'pending_verification',
  'verified',
  'rejected',
};

class LandlordPaymentHistoryEntry {
  const LandlordPaymentHistoryEntry({
    required this.paymentId,
    required this.landlordId,
    required this.status,
    required this.amountPaise,
    required this.submittedAt,
    required this.tenantName,
    required this.propertyName,
    required this.unitLabel,
    this.tenantId,
    this.propertyId,
    this.billingMonth,
    this.reviewedAt,
    this.transactionRef,
    this.rejectionReason,
    this.rejectionExplanation,
    this.proofUrl,
    this.leaseStatus,
  });

  final String paymentId;
  final String landlordId;
  final String status;
  final int amountPaise;
  final DateTime submittedAt;
  final String tenantName;
  final String propertyName;
  final String unitLabel;
  final String? tenantId;
  final String? propertyId;
  final String? billingMonth;
  final DateTime? reviewedAt;
  final String? transactionRef;
  final String? rejectionReason;
  final String? rejectionExplanation;
  final String? proofUrl;
  final String? leaseStatus;

  factory LandlordPaymentHistoryEntry.fromRecords({
    required String paymentId,
    required String landlordId,
    required Map<String, dynamic> payment,
    Map<String, dynamic>? lease,
    Map<String, dynamic>? rentCharge,
    Map<String, dynamic>? property,
    Map<String, dynamic>? unit,
  }) {
    String requiredString(Map<String, dynamic> data, String field) {
      final value = data[field];
      if (value is! String || value.trim().isEmpty) {
        throw FormatException('Payment archive record is missing $field.');
      }
      return value.trim();
    }

    String? optionalString(Map<String, dynamic>? data, String field) {
      final value = data?[field];
      if (value == null) return null;
      if (value is! String || value.trim().isEmpty) {
        throw FormatException('Payment archive record has invalid $field.');
      }
      return value.trim();
    }

    final paymentLandlordId = requiredString(payment, 'landlordId');
    final tenantId = optionalString(payment, 'tenantId');
    final propertyId = optionalString(payment, 'propertyId');
    final leaseId = optionalString(payment, 'leaseId');
    final rentChargeId = optionalString(payment, 'rentChargeId');
    final unitId = optionalString(payment, 'unitId');
    final status = payment['status'];
    final amountPaise = payment['amountDue'];
    final submittedAt = payment['submittedAt'];
    final reviewedAt = payment['reviewedAt'];

    if (paymentLandlordId != landlordId ||
        status is! String ||
        !landlordPaymentHistoryStatuses.contains(status) ||
        amountPaise is! int ||
        amountPaise < 0 ||
        amountPaise > 9007199254740991 ||
        submittedAt is! Timestamp ||
        (reviewedAt != null && reviewedAt is! Timestamp)) {
      throw const FormatException('Payment archive record is invalid.');
    }

    final leaseStatus = lease?['status'];
    final leaseMatches =
        leaseId != null &&
        tenantId != null &&
        propertyId != null &&
        unitId != null &&
        lease != null &&
        lease['tenantId'] == tenantId &&
        lease['landlordId'] == landlordId &&
        lease['propertyId'] == propertyId &&
        lease['unitId'] == unitId &&
        (leaseStatus == 'active' || leaseStatus == 'ended');
    final rentChargeMatches =
        rentChargeId != null &&
        tenantId != null &&
        propertyId != null &&
        unitId != null &&
        leaseId != null &&
        rentCharge != null &&
        rentCharge['tenantId'] == tenantId &&
        rentCharge['landlordId'] == landlordId &&
        rentCharge['leaseId'] == leaseId &&
        rentCharge['propertyId'] == propertyId &&
        rentCharge['unitId'] == unitId;
    final propertyMatches =
        propertyId != null &&
        property != null &&
        property['landlordId'] == landlordId;
    final unitMatches =
        propertyId != null &&
        unitId != null &&
        unit != null &&
        unit['landlordId'] == landlordId &&
        unit['propertyId'] == propertyId;

    final proofUrl = _safeProofUrl(payment);
    final propertyMismatch = property != null && !propertyMatches;
    final propertyName = leaseMatches && !propertyMismatch
        ? _nonEmptyString(lease['propertyName'])
        : null;
    final tenantName = leaseMatches
        ? _nonEmptyString(lease['tenantName'])
        : null;
    final historicalUnitLabel = leaseMatches && (unit == null || unitMatches)
        ? _nonEmptyString(lease['roomNumber'])
        : null;
    final currentPropertyName = propertyMatches
        ? _nonEmptyString(property['name'])
        : null;
    final billingMonth = rentChargeMatches
        ? _validBillingMonth(rentCharge['billingMonth'])
        : null;

    return LandlordPaymentHistoryEntry(
      paymentId: paymentId,
      landlordId: paymentLandlordId,
      status: status,
      amountPaise: amountPaise,
      submittedAt: submittedAt.toDate(),
      tenantId: tenantId,
      propertyId: propertyId,
      billingMonth: billingMonth,
      reviewedAt: (reviewedAt as Timestamp?)?.toDate(),
      transactionRef: optionalString(payment, 'transactionRef'),
      rejectionReason: optionalString(payment, 'rejectionReason'),
      rejectionExplanation: optionalString(payment, 'rejectionExplanation'),
      proofUrl: proofUrl,
      leaseStatus: leaseMatches ? leaseStatus as String : null,
      tenantName: tenantName ?? 'Tenant details unavailable',
      propertyName:
          propertyName ?? currentPropertyName ?? 'Property details unavailable',
      unitLabel: historicalUnitLabel ?? 'Unit details unavailable',
    );
  }

  static String? _nonEmptyString(Object? value) {
    if (value is! String || value.trim().isEmpty) return null;
    return value.trim();
  }

  static String? _validBillingMonth(Object? value) {
    if (value is! String ||
        !RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(value)) {
      return null;
    }
    return value;
  }

  static String? _safeProofUrl(Map<String, dynamic> payment) {
    if (payment['proofCleanup'] is Map &&
        payment['proofCleanup']['status'] == 'deleted') {
      return null;
    }
    final proof = payment['proof'];
    if (proof is! Map ||
        proof['provider'] != 'cloudinary' ||
        proof['resourceType'] != 'image' ||
        proof['secureUrl'] is! String) {
      return null;
    }
    final uri = Uri.tryParse(proof['secureUrl'] as String);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host != 'res.cloudinary.com' ||
        uri.userInfo.isNotEmpty) {
      return null;
    }
    return uri.toString();
  }
}

typedef LandlordPaymentDocument = MapEntry<String, Map<String, dynamic>>;
typedef LandlordPaymentDocumentStream =
    Stream<List<LandlordPaymentDocument>> Function(String landlordId);
typedef LandlordHistoryDocumentGetter = Future<Map<String, dynamic>?> Function(
  String collection,
  String id,
);
typedef LandlordHistoryRoleGetter = Future<String?> Function();

abstract interface class LandlordPaymentHistoryRepository {
  Stream<List<LandlordPaymentHistoryEntry>> watchPayments();
}

class FirebaseLandlordPaymentHistoryRepository
    implements LandlordPaymentHistoryRepository {
  FirebaseLandlordPaymentHistoryRepository({
    FirebaseAuth? auth,
    FirebaseFirestore? firestore,
    String? Function()? uidProvider,
    LandlordHistoryRoleGetter? roleProvider,
    LandlordPaymentDocumentStream? watchDocuments,
    LandlordHistoryDocumentGetter? getDocument,
  }) : this._(
         auth,
         firestore,
         uidProvider,
         roleProvider,
         watchDocuments,
         getDocument,
       );

  FirebaseLandlordPaymentHistoryRepository._(
    this._auth,
    this._firestore,
    this._uidProvider,
    this._roleProvider,
    this._watchDocuments,
    this._getDocument,
  );

  final FirebaseAuth? _auth;
  final FirebaseFirestore? _firestore;
  final String? Function()? _uidProvider;
  final LandlordHistoryRoleGetter? _roleProvider;
  final LandlordPaymentDocumentStream? _watchDocuments;
  final LandlordHistoryDocumentGetter? _getDocument;

  Future<String> _requireLandlordUid() async {
    final user =
        _auth?.currentUser ??
        ((_uidProvider == null || _roleProvider == null)
            ? FirebaseAuth.instance.currentUser
            : null);
    final landlordId = _uidProvider?.call() ?? user?.uid;
    if (landlordId == null) {
      throw StateError('Sign in with a landlord account to view payments.');
    }
    final role = _roleProvider != null
        ? await _roleProvider()
        : (await user?.getIdTokenResult())?.claims?['role'];
    if (role != 'landlord') {
      throw StateError('Only landlords can view payment history.');
    }
    return landlordId;
  }

  Future<Map<String, dynamic>?> _readDocument(
    String collection,
    String id,
  ) async {
    try {
      if (_getDocument != null) {
        return await _getDocument(collection, id);
      }
      final snapshot = await (_firestore ?? FirebaseFirestore.instance)
          .collection(collection)
          .doc(id)
          .get();
      return snapshot.data();
    } on FirebaseException catch (error) {
      if (error.code == 'permission-denied' || error.code == 'not-found') {
        return null;
      }
      rethrow;
    }
  }

  @override
  Stream<List<LandlordPaymentHistoryEntry>> watchPayments() async* {
    final landlordId = await _requireLandlordUid();
    final documents =
        _watchDocuments?.call(landlordId) ??
        (_firestore ?? FirebaseFirestore.instance)
            .collection('payments')
            .where('landlordId', isEqualTo: landlordId)
            .orderBy('submittedAt', descending: true)
            .snapshots()
            .map(
              (snapshot) => snapshot.docs
                  .map((doc) => MapEntry(doc.id, doc.data()))
                  .toList(growable: false),
            );

    final linkedDocumentReads = <String, Future<Map<String, dynamic>?>>{};
    Future<Map<String, dynamic>?> readLinked(String collection, String? id) {
      if (id == null) return Future.value(null);
      final key = '$collection/$id';
      return linkedDocumentReads.putIfAbsent(
        key,
        () => _readDocument(collection, id),
      );
    }

    await for (final records in documents) {
      final entries = await Future.wait(
        records.map((record) async {
          final payment = record.value;
          if (payment['landlordId'] != landlordId) {
            throw const FormatException(
              'Payment archive contains another landlord’s record.',
            );
          }
          final leaseId = _optionalId(payment, 'leaseId');
          final rentChargeId = _optionalId(payment, 'rentChargeId');
          final propertyId = _optionalId(payment, 'propertyId');
          final unitId = _optionalId(payment, 'unitId');
          final linked = await Future.wait([
            readLinked('leases', leaseId),
            readLinked('rentCharges', rentChargeId),
            readLinked('properties', propertyId),
            readLinked('units', unitId),
          ]);
          return LandlordPaymentHistoryEntry.fromRecords(
            paymentId: record.key,
            landlordId: landlordId,
            payment: payment,
            lease: linked[0],
            rentCharge: linked[1],
            property: linked[2],
            unit: linked[3],
          );
        }),
      );
      entries.sort(
        (left, right) => right.submittedAt.compareTo(left.submittedAt),
      );
      yield List.unmodifiable(entries);
    }
  }

  static String? _optionalId(Map<String, dynamic> payment, String field) {
    final value = payment[field];
    if (value == null) return null;
    if (value is! String || value.trim().isEmpty) {
      throw FormatException('Payment archive record has invalid $field.');
    }
    return value.trim();
  }
}
