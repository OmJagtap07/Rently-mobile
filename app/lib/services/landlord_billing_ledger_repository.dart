import 'backend.dart';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'security_deposit_repository.dart';

const landlordBillingStatuses = {
  'draft',
  'sent',
  'settled',
  'in_review',
  'rejected',
  'overdue',
  'unpaid',
};

class BillingLedgerLease {
  const BillingLedgerLease({
    required this.id,
    required this.tenantId,
    required this.propertyId,
    required this.unitId,
    required this.tenantName,
    required this.propertyName,
    required this.roomNumber,
    required this.status,
  });

  final String id;
  final String tenantId;
  final String propertyId;
  final String unitId;
  final String tenantName;
  final String propertyName;
  final String roomNumber;
  final String status;

  factory BillingLedgerLease.fromDocument(
    QueryDocumentSnapshot<Map<String, dynamic>> document,
  ) {
    final data = document.data();
    String requiredId(String field) {
      final value = data[field];
      if (value is! String || value.trim().isEmpty) {
        throw FormatException('Ledger lease is missing $field.');
      }
      return value.trim();
    }

    String label(String field, String fallback) {
      final value = data[field];
      return value is String && value.trim().isNotEmpty
          ? value.trim()
          : fallback;
    }

    final status = data['status'];
    if (status is! String || !const {'active', 'ended'}.contains(status)) {
      throw const FormatException('Ledger lease has an invalid status.');
    }
    return BillingLedgerLease(
      id: document.id,
      tenantId: requiredId('tenantId'),
      propertyId: requiredId('propertyId'),
      unitId: requiredId('unitId'),
      tenantName: label('tenantName', 'Tenant'),
      propertyName: label('propertyName', 'Property'),
      roomNumber: label('roomNumber', '—'),
      status: status,
    );
  }
}

class BillingLedgerRentCharge {
  const BillingLedgerRentCharge({
    required this.id,
    required this.leaseId,
    required this.tenantId,
    required this.propertyId,
    required this.unitId,
    required this.billingMonth,
    required this.status,
    required this.lineItems,
    required this.totalPaise,
    required this.dueDate,
    required this.createdAt,
    this.finalizedAt,
    this.paidAt,
  });

  final String id;
  final String leaseId;
  final String tenantId;
  final String propertyId;
  final String unitId;
  final String billingMonth;
  final String status;
  final List<BillingLedgerLineItem> lineItems;
  final int totalPaise;
  final String dueDate;
  final DateTime createdAt;
  final DateTime? finalizedAt;
  final DateTime? paidAt;

  factory BillingLedgerRentCharge.fromDocument(
    QueryDocumentSnapshot<Map<String, dynamic>> document,
  ) {
    final data = document.data();
    String requiredString(String field) {
      final value = data[field];
      if (value is! String || value.trim().isEmpty) {
        throw FormatException('Ledger bill is missing $field.');
      }
      return value.trim();
    }

    final status = data['status'];
    final month = data['billingMonth'];
    final total = data['total'];
    final dueDate = data['dueDate'];
    final createdAt = data['createdAt'];
    final finalizedAt = data['finalizedAt'];
    final paidAt = data['paidAt'];
    final rawLineItems = data['lineItems'];
    if (status is! String ||
        !const {
          'draft',
          'finalized',
          'due',
          'overdue',
          'payment_pending',
          'paid',
        }.contains(status) ||
        month is! String ||
        !RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(month) ||
        total is! int ||
        total < 0 ||
        total > 9007199254740991 ||
        dueDate is! String ||
        _parseIsoDateOnly(dueDate) == null ||
        createdAt is! Timestamp ||
        (finalizedAt != null && finalizedAt is! Timestamp) ||
        (paidAt != null && paidAt is! Timestamp) ||
        rawLineItems is! List) {
      throw const FormatException('Ledger bill has invalid financial data.');
    }
    final lineItems = rawLineItems
        .map((item) => BillingLedgerLineItem.fromValue(item))
        .toList(growable: false);
    if (lineItems.isEmpty ||
        lineItems.fold<int>(0, (total, item) => total + item.amountPaise) !=
            data['subtotal']) {
      throw const FormatException('Ledger bill line items do not reconcile.');
    }
    return BillingLedgerRentCharge(
      id: document.id,
      leaseId: requiredString('leaseId'),
      tenantId: requiredString('tenantId'),
      propertyId: requiredString('propertyId'),
      unitId: requiredString('unitId'),
      billingMonth: month,
      status: status,
      lineItems: lineItems,
      totalPaise: total,
      dueDate: dueDate,
      createdAt: createdAt.toDate(),
      finalizedAt: (finalizedAt as Timestamp?)?.toDate(),
      paidAt: (paidAt as Timestamp?)?.toDate(),
    );
  }
}

class BillingLedgerLineItem {
  const BillingLedgerLineItem({
    required this.type,
    required this.label,
    required this.amountPaise,
  });

  final String type;
  final String label;
  final int amountPaise;

  factory BillingLedgerLineItem.fromValue(Object? value) {
    if (value is! Map ||
        value['type'] is! String ||
        value['label'] is! String ||
        value['amount'] is! int ||
        (value['amount'] as int) < 0) {
      throw const FormatException('Ledger bill line item is invalid.');
    }
    return BillingLedgerLineItem(
      type: value['type'] as String,
      label: value['label'] as String,
      amountPaise: value['amount'] as int,
    );
  }
}

class BillingLedgerPaymentAttempt {
  const BillingLedgerPaymentAttempt({
    required this.id,
    required this.rentChargeId,
    required this.amountPaise,
    required this.status,
    required this.submittedAt,
    this.transactionRef,
    this.reviewedAt,
    this.reviewedBy,
    this.rejectionReason,
    this.rejectionExplanation,
    this.proofUrl,
  });

  final String id;
  final String rentChargeId;
  final int amountPaise;
  final String status;
  final DateTime submittedAt;
  final String? transactionRef;
  final DateTime? reviewedAt;
  final String? reviewedBy;
  final String? rejectionReason;
  final String? rejectionExplanation;
  final String? proofUrl;

  factory BillingLedgerPaymentAttempt.fromDocument(
    QueryDocumentSnapshot<Map<String, dynamic>> document,
  ) {
    final data = document.data();
    final amount = data['amountDue'];
    final status = data['status'];
    final submittedAt = data['submittedAt'];
    final rentChargeId = data['rentChargeId'];
    final reviewedAt = data['reviewedAt'];
    final transactionRef = data['transactionRef'];
    final reviewedBy = data['reviewedBy'];
    final rejectionReason = data['rejectionReason'];
    final rejectionExplanation = data['rejectionExplanation'];
    if (amount is! int ||
        amount < 0 ||
        status is! String ||
        !const {
          'pending_verification',
          'verified',
          'rejected',
        }.contains(status) ||
        submittedAt is! Timestamp ||
        rentChargeId is! String ||
        rentChargeId.isEmpty ||
        (reviewedAt != null && reviewedAt is! Timestamp) ||
        (transactionRef != null && transactionRef is! String) ||
        (reviewedBy != null && reviewedBy is! String) ||
        (rejectionReason != null && rejectionReason is! String) ||
        (rejectionExplanation != null && rejectionExplanation is! String)) {
      throw const FormatException('Ledger payment attempt is invalid.');
    }
    return BillingLedgerPaymentAttempt(
      id: document.id,
      rentChargeId: rentChargeId,
      amountPaise: amount,
      status: status,
      submittedAt: submittedAt.toDate(),
      transactionRef: transactionRef as String?,
      reviewedAt: (reviewedAt as Timestamp?)?.toDate(),
      reviewedBy: reviewedBy as String?,
      rejectionReason: rejectionReason as String?,
      rejectionExplanation: rejectionExplanation as String?,
      proofUrl: _safeProofUrl(data),
    );
  }
}

class BillingLedgerSnapshot {
  const BillingLedgerSnapshot({
    required this.leases,
    required this.rentCharges,
    required this.paymentAttempts,
    required this.securityDeposits,
    required this.depositAttempts,
  });

  final List<BillingLedgerLease> leases;
  final List<BillingLedgerRentCharge> rentCharges;
  final List<BillingLedgerPaymentAttempt> paymentAttempts;
  final List<SecurityDepositSummary> securityDeposits;
  final List<SecurityDepositAttempt> depositAttempts;
}

abstract interface class LandlordBillingLedgerRepository {
  Future<BillingLedgerSnapshot> load({
    required DateTime startDate,
    required DateTime endDate,
  });

  Future<bool> sendReminder(String rentChargeId);
}

class FirebaseLandlordBillingLedgerRepository
    implements LandlordBillingLedgerRepository {
  FirebaseLandlordBillingLedgerRepository({
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
    FirebaseFunctions? functions,
  }) : _firestore = firestore ?? FirebaseFirestore.instance,
       _auth = auth ?? FirebaseAuth.instance,
       _functions = functions ?? FirebaseFunctions.instance;

  final FirebaseFirestore _firestore;
  final FirebaseAuth _auth;
  final FirebaseFunctions _functions;

  @override
  Future<BillingLedgerSnapshot> load({
    required DateTime startDate,
    required DateTime endDate,
  }) async {
    if (startDate.isAfter(endDate)) {
      throw ArgumentError(
        'The ledger start date must not follow its end date.',
      );
    }
    final user = _auth.currentUser;
    if (user == null) {
      throw StateError('Sign in with a landlord account to view the ledger.');
    }
    final role = (await user.getIdTokenResult()).claims?['role'];
    if (role != 'landlord') {
      throw StateError('Only landlords can view the billing ledger.');
    }
    final landlordId = user.uid;
    final firstMonth = _monthOf(startDate);
    final lastMonth = _monthOf(endDate);
    final endExclusive = DateTime(endDate.year, endDate.month, endDate.day + 1);
    final startTimestamp = Timestamp.fromDate(startDate);
    final endTimestamp = Timestamp.fromDate(endExclusive);

    final queries = await Future.wait([
      _readAll(
        _firestore
            .collection('leases')
            .where('landlordId', isEqualTo: landlordId),
      ),
      _readAll(
        _firestore
            .collection('rentCharges')
            .where('landlordId', isEqualTo: landlordId)
            .where('billingMonth', isGreaterThanOrEqualTo: firstMonth)
            .where('billingMonth', isLessThanOrEqualTo: lastMonth),
      ),
      _readAll(
        _firestore
            .collection('securityDeposits')
            .where('landlordId', isEqualTo: landlordId),
      ),
      _readAll(
        _firestore
            .collection('securityDepositAttempts')
            .where('landlordId', isEqualTo: landlordId)
            .where('submittedAt', isGreaterThanOrEqualTo: startTimestamp)
            .where('submittedAt', isLessThan: endTimestamp),
      ),
    ]);

    final leaseDocuments = queries[0];
    final chargeDocuments = queries[1];
    final depositDocuments = queries[2];
    final depositAttemptDocuments = queries[3];
    final paymentAttempts = <BillingLedgerPaymentAttempt>[];
    final chargeIds = chargeDocuments.map((document) => document.id).toList();
    for (var start = 0; start < chargeIds.length; start += 30) {
      final batch = chargeIds.skip(start).take(30).toList(growable: false);
      if (batch.isEmpty) continue;
      final paymentDocuments = await _readAll(
        _firestore
            .collection('payments')
            .where('landlordId', isEqualTo: landlordId)
            .where('rentChargeId', whereIn: batch),
      );
      paymentAttempts.addAll(
        paymentDocuments.map(BillingLedgerPaymentAttempt.fromDocument),
      );
    }

    if (_auth.currentUser?.uid != landlordId) {
      throw StateError(
        'The authenticated account changed while loading ledger.',
      );
    }
    return BillingLedgerSnapshot(
      leases: leaseDocuments.map(BillingLedgerLease.fromDocument).toList(),
      rentCharges: chargeDocuments
          .map(BillingLedgerRentCharge.fromDocument)
          .where(
            (charge) =>
                !_parseIsoDateOnly(charge.dueDate)!.isBefore(
                  DateTime(startDate.year, startDate.month, startDate.day),
                ) &&
                _parseIsoDateOnly(charge.dueDate)!.isBefore(endExclusive),
          )
          .toList(growable: false),
      paymentAttempts: paymentAttempts,
      securityDeposits: depositDocuments
          .map((document) => SecurityDepositSummary.fromMap(document.data()))
          .toList(growable: false),
      depositAttempts: depositAttemptDocuments
          .map(SecurityDepositAttempt.fromDocument)
          .toList(growable: false),
    );
  }

  @override
  Future<bool> sendReminder(String rentChargeId) async {
    if (rentChargeId.trim().isEmpty || rentChargeId.contains('/')) {
      throw ArgumentError.value(rentChargeId, 'rentChargeId');
    }
    final response = await _functions.backendCallable('sendRentReminder').call({
      'rentChargeId': rentChargeId,
    });
    final data = response.data;
    if (data is! Map || data['success'] != true || data['sent'] is! bool) {
      throw StateError('sendRentReminder returned an invalid response.');
    }
    return data['sent'] as bool;
  }

  Future<List<QueryDocumentSnapshot<Map<String, dynamic>>>> _readAll(
    Query<Map<String, dynamic>> query,
  ) async {
    final snapshot = await query.get();
    return snapshot.docs;
  }

  static String _monthOf(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}';
}

String? _safeProofUrl(Map<String, dynamic> data) {
  final proof = data['proof'];
  if (proof is! Map || proof['secureUrl'] is! String) return null;
  final uri = Uri.tryParse(proof['secureUrl'] as String);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host != 'res.cloudinary.com' ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  return uri.toString();
}

DateTime? _parseIsoDateOnly(String value) {
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return null;
  final date = DateTime.tryParse('${value}T00:00:00.000');
  if (date == null || date.toIso8601String().substring(0, 10) != value) {
    return null;
  }
  return date;
}
