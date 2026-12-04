import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

const tenantPaymentStatuses = {'pending_verification', 'verified', 'rejected'};

class TenantPaymentHistoryEntry {
  const TenantPaymentHistoryEntry({
    required this.paymentId,
    required this.rentChargeId,
    required this.billingMonth,
    required this.amountPaise,
    required this.status,
    required this.submittedAt,
    required this.transactionRef,
    this.reviewedAt,
    this.rejectionReason,
    this.rejectionExplanation,
    this.proofUrl,
  });

  final String paymentId;
  final String rentChargeId;
  final String billingMonth;
  final int amountPaise;
  final String status;
  final DateTime submittedAt;
  final DateTime? reviewedAt;
  final String transactionRef;
  final String? rejectionReason;
  final String? rejectionExplanation;
  final String? proofUrl;

  factory TenantPaymentHistoryEntry.fromRecords({
    required String paymentId,
    required String tenantId,
    required Map<String, dynamic> payment,
    required Map<String, dynamic> rentCharge,
  }) {
    String requiredString(Map<String, dynamic> data, String field) {
      final value = data[field];
      if (value is! String || value.trim().isEmpty) {
        throw FormatException('Payment history record is missing $field.');
      }
      return value.trim();
    }

    final paymentTenantId = requiredString(payment, 'tenantId');
    final rentChargeId = requiredString(payment, 'rentChargeId');
    final billingMonth = rentCharge['billingMonth'];
    final amountPaise = payment['amountDue'];
    final status = payment['status'];
    final submittedAt = payment['submittedAt'];
    final reviewedAt = payment['reviewedAt'];
    final transactionRef = requiredString(payment, 'transactionRef');

    if (paymentTenantId != tenantId ||
        rentCharge['tenantId'] != tenantId ||
        rentCharge['status'] == 'draft' ||
        billingMonth is! String ||
        !RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(billingMonth) ||
        amountPaise is! int ||
        amountPaise < 0 ||
        amountPaise > 9007199254740991 ||
        status is! String ||
        !tenantPaymentStatuses.contains(status) ||
        submittedAt is! Timestamp ||
        (reviewedAt != null && reviewedAt is! Timestamp)) {
      throw const FormatException('Payment history record is invalid.');
    }

    final rejectionReason = _optionalString(payment, 'rejectionReason');
    final rejectionExplanation = _optionalString(
      payment,
      'rejectionExplanation',
    );
    if (status == 'rejected' && rejectionReason == null) {
      throw const FormatException(
        'Rejected payment is missing its rejection reason.',
      );
    }

    final proofUrl = _safeProofUrl(payment);
    return TenantPaymentHistoryEntry(
      paymentId: paymentId,
      rentChargeId: rentChargeId,
      billingMonth: billingMonth,
      amountPaise: amountPaise,
      status: status,
      submittedAt: submittedAt.toDate(),
      reviewedAt: (reviewedAt as Timestamp?)?.toDate(),
      transactionRef: transactionRef,
      rejectionReason: rejectionReason,
      rejectionExplanation: rejectionExplanation,
      proofUrl: proofUrl,
    );
  }

  static String? _optionalString(Map<String, dynamic> data, String field) {
    final value = data[field];
    if (value == null) return null;
    if (value is! String || value.trim().isEmpty) {
      throw FormatException('Payment history record has invalid $field.');
    }
    return value.trim();
  }

  static String? _safeProofUrl(Map<String, dynamic> payment) {
    final proofCleanup = payment['proofCleanup'];
    if (proofCleanup is Map && proofCleanup['status'] == 'deleted') {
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

typedef TenantPaymentDocumentData = MapEntry<String, Map<String, dynamic>>;
typedef TenantPaymentDocumentStream =
    Stream<List<TenantPaymentDocumentData>> Function(String tenantId);
typedef TenantRentChargeGetter = Future<Map<String, dynamic>?> Function(
  String tenantId,
  String rentChargeId,
);

abstract interface class TenantPaymentHistoryRepository {
  Stream<List<TenantPaymentHistoryEntry>> watchTenantPayments();
}

class FirestoreTenantPaymentHistoryRepository
    implements TenantPaymentHistoryRepository {
  FirestoreTenantPaymentHistoryRepository({
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
    String? Function()? uidProvider,
    TenantPaymentDocumentStream? watchDocuments,
    TenantRentChargeGetter? getRentCharge,
  }) : this._(firestore, auth, uidProvider, watchDocuments, getRentCharge);

  FirestoreTenantPaymentHistoryRepository._(
    this._firestore,
    this._auth,
    this._uidProvider,
    this._watchDocuments,
    this._getRentCharge,
  );

  final FirebaseFirestore? _firestore;
  final FirebaseAuth? _auth;
  final String? Function()? _uidProvider;
  final TenantPaymentDocumentStream? _watchDocuments;
  final TenantRentChargeGetter? _getRentCharge;

  @override
  Stream<List<TenantPaymentHistoryEntry>> watchTenantPayments() {
    final tenantId =
        _uidProvider?.call() ??
        (_auth ?? FirebaseAuth.instance).currentUser?.uid;
    if (tenantId == null) {
      return Stream.error(StateError('User is not authenticated.'));
    }

    final documents =
        _watchDocuments?.call(tenantId) ??
        (_firestore ?? FirebaseFirestore.instance)
            .collection('payments')
            .where('tenantId', isEqualTo: tenantId)
            .orderBy('submittedAt', descending: true)
            .snapshots()
            .map(
              (snapshot) => snapshot.docs
                  .map((doc) => MapEntry(doc.id, doc.data()))
                  .toList(growable: false),
            );

    return documents.asyncMap((records) async {
      final rentChargeFutures = <String, Future<Map<String, dynamic>?>>{};
      Future<Map<String, dynamic>?> loadRentCharge(String rentChargeId) =>
          rentChargeFutures.putIfAbsent(
            rentChargeId,
            () => _getRentCharge != null
                ? _getRentCharge(tenantId, rentChargeId)
                : (_firestore ?? FirebaseFirestore.instance)
                      .collection('rentCharges')
                      .doc(rentChargeId)
                      .get()
                      .then((snapshot) => snapshot.data()),
          );

      final entries = await Future.wait(
        records.map((record) async {
          if (record.value['tenantId'] != tenantId) {
            throw const FormatException(
              'Payment history contains a different tenant.',
            );
          }
          final rentChargeId = record.value['rentChargeId'];
          if (rentChargeId is! String || rentChargeId.trim().isEmpty) {
            throw const FormatException(
              'Payment history record has no rent charge.',
            );
          }
          final rentCharge = await loadRentCharge(rentChargeId.trim());
          if (rentCharge == null) {
            throw const FormatException(
              'Payment history is missing its rent charge.',
            );
          }
          return TenantPaymentHistoryEntry.fromRecords(
            paymentId: record.key,
            tenantId: tenantId,
            payment: record.value,
            rentCharge: rentCharge,
          );
        }),
      );
      entries.sort(
        (left, right) => right.submittedAt.compareTo(left.submittedAt),
      );
      return List.unmodifiable(entries);
    });
  }
}
