import 'dart:typed_data';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

const maxSecurityDepositProofBytes = 5000000;

class SecurityDepositSummary {
  const SecurityDepositSummary({
    required this.leaseId,
    required this.tenantId,
    required this.landlordId,
    required this.propertyId,
    required this.unitId,
    required this.amountRequiredPaise,
    required this.amountVerifiedPaise,
    required this.status,
    required this.pendingAttemptId,
    required this.tenantName,
    required this.propertyName,
    required this.roomNumber,
  });

  final String leaseId;
  final String tenantId;
  final String landlordId;
  final String propertyId;
  final String unitId;
  final int amountRequiredPaise;
  final int amountVerifiedPaise;
  final String status;
  final String? pendingAttemptId;
  final String tenantName;
  final String propertyName;
  final String roomNumber;

  int get outstandingPaise => amountRequiredPaise - amountVerifiedPaise;

  factory SecurityDepositSummary.fromMap(Map<String, dynamic> data) {
    String requiredString(String field) {
      final value = data[field];
      if (value is! String || value.trim().isEmpty) {
        throw FormatException('Security deposit is missing $field.');
      }
      return value;
    }

    final required = data['amountRequiredPaise'];
    final verified = data['amountVerifiedPaise'];
    final status = requiredString('status');
    final pendingAttemptId = data['pendingAttemptId'];
    if (required is! int ||
        verified is! int ||
        required < 0 ||
        verified < 0 ||
        verified > required ||
        (pendingAttemptId != null && pendingAttemptId is! String) ||
        !const {
          'not_required',
          'unpaid',
          'partially_received',
          'pending_verification',
          'received',
        }.contains(status)) {
      throw const FormatException('Security deposit fields are invalid.');
    }
    return SecurityDepositSummary(
      leaseId: requiredString('leaseId'),
      tenantId: requiredString('tenantId'),
      landlordId: requiredString('landlordId'),
      propertyId: requiredString('propertyId'),
      unitId: requiredString('unitId'),
      amountRequiredPaise: required,
      amountVerifiedPaise: verified,
      status: status,
      pendingAttemptId: pendingAttemptId as String?,
      tenantName: data['tenantName'] is String
          ? (data['tenantName'] as String).trim()
          : '',
      propertyName: data['propertyName'] is String
          ? (data['propertyName'] as String).trim()
          : '',
      roomNumber: data['roomNumber'] is String
          ? (data['roomNumber'] as String).trim()
          : '',
    );
  }
}

class SecurityDepositAttempt {
  const SecurityDepositAttempt({
    required this.id,
    required this.leaseId,
    required this.tenantId,
    required this.landlordId,
    required this.propertyId,
    required this.unitId,
    required this.amountPaise,
    required this.transactionRef,
    required this.status,
    required this.submittedAt,
    required this.proofUrl,
    required this.tenantName,
    required this.propertyName,
    required this.roomNumber,
    this.rejectionReason,
  });

  final String id;
  final String leaseId;
  final String tenantId;
  final String landlordId;
  final String propertyId;
  final String unitId;
  final int amountPaise;
  final String transactionRef;
  final String status;
  final DateTime submittedAt;
  final String proofUrl;
  final String tenantName;
  final String propertyName;
  final String roomNumber;
  final String? rejectionReason;

  factory SecurityDepositAttempt.fromDocument(
    DocumentSnapshot<Map<String, dynamic>> document,
  ) {
    final data = document.data();
    if (data == null) {
      throw const FormatException('Security-deposit attempt is unavailable.');
    }
    String requiredString(String field) {
      final value = data[field];
      if (value is! String || value.trim().isEmpty) {
        throw FormatException('Security-deposit attempt is missing $field.');
      }
      return value;
    }

    final amount = data['amountPaise'];
    final submittedAt = data['submittedAt'];
    final proofData = data['proof'];
    if (amount is! int ||
        amount <= 0 ||
        submittedAt is! Timestamp ||
        proofData is! Map ||
        !const {
          'pending_verification',
          'verified',
          'rejected',
        }.contains(data['status'])) {
      throw const FormatException('Security-deposit attempt is invalid.');
    }
    final proof = Map<String, dynamic>.from(proofData);
    final proofUrl = proof['secureUrl'];
    final proofUri = proofUrl is String ? Uri.tryParse(proofUrl) : null;
    if (proof['provider'] != 'cloudinary' ||
        proof['resourceType'] != 'image' ||
        proofUri == null ||
        proofUri.scheme != 'https') {
      throw const FormatException(
        'Security-deposit proof metadata is invalid.',
      );
    }
    final rejectionReason = data['rejectionReason'];
    if (rejectionReason != null && rejectionReason is! String) {
      throw const FormatException(
        'Security-deposit rejection reason is invalid.',
      );
    }
    return SecurityDepositAttempt(
      id: document.id,
      leaseId: requiredString('leaseId'),
      tenantId: requiredString('tenantId'),
      landlordId: requiredString('landlordId'),
      propertyId: requiredString('propertyId'),
      unitId: requiredString('unitId'),
      amountPaise: amount,
      transactionRef: requiredString('transactionRef'),
      status: data['status'] as String,
      submittedAt: submittedAt.toDate(),
      proofUrl: proofUrl as String,
      tenantName: data['tenantName'] is String
          ? (data['tenantName'] as String).trim()
          : '',
      propertyName: data['propertyName'] is String
          ? (data['propertyName'] as String).trim()
          : '',
      roomNumber: data['roomNumber'] is String
          ? (data['roomNumber'] as String).trim()
          : '',
      rejectionReason: rejectionReason as String?,
    );
  }
}

class PreparedSecurityDepositUpload {
  const PreparedSecurityDepositUpload({
    required this.uploadIntentId,
    required this.uploadUri,
    required this.uploadToken,
  });

  final String uploadIntentId;
  final Uri uploadUri;
  final String uploadToken;
}

abstract interface class SecurityDepositRepository {
  String get authenticatedUid;

  Stream<String?> get authenticatedUserChanges;

  Stream<SecurityDepositSummary?> watchDeposit(String leaseId);

  Stream<List<SecurityDepositAttempt>> watchTenantAttempts(String leaseId);

  Stream<List<SecurityDepositSummary>> watchLandlordDeposits();

  Stream<List<SecurityDepositAttempt>> watchPendingLandlordAttempts();

  Future<PreparedSecurityDepositUpload> prepareProofUpload({
    required String leaseId,
    required String idempotencyKey,
    required String format,
    required int bytes,
  });

  Future<void> uploadProof({
    required PreparedSecurityDepositUpload permission,
    required Uint8List bytes,
    required String format,
  });

  Future<Map<String, dynamic>> submit({
    required String leaseId,
    required String uploadIntentId,
    required String idempotencyKey,
    required int amountPaise,
    required String transactionRef,
  });

  Future<void> review({
    required String attemptId,
    required String decision,
    String? rejectionReason,
  });
}

class FirebaseSecurityDepositRepository implements SecurityDepositRepository {
  FirebaseSecurityDepositRepository({
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
    FirebaseFunctions? functions,
    http.Client? httpClient,
  }) : _firestore = firestore ?? FirebaseFirestore.instance,
       _auth = auth ?? FirebaseAuth.instance,
       _functions = functions ?? FirebaseFunctions.instance,
       _httpClient = httpClient ?? http.Client();

  final FirebaseFirestore _firestore;
  final FirebaseAuth _auth;
  final FirebaseFunctions _functions;
  final http.Client _httpClient;

  @override
  String get authenticatedUid {
    final uid = _auth.currentUser?.uid;
    if (uid == null || uid.isEmpty) {
      throw StateError('User is not authenticated.');
    }
    return uid;
  }

  @override
  Stream<String?> get authenticatedUserChanges =>
      _auth.authStateChanges().map((user) => user?.uid);

  @override
  Stream<SecurityDepositSummary?> watchDeposit(String leaseId) {
    final uid = authenticatedUid;
    return _firestore
        .collection('securityDeposits')
        .doc(leaseId)
        .snapshots()
        .map((document) {
          _requireSameAccount(uid);
          return document.exists
              ? SecurityDepositSummary.fromMap(document.data()!)
              : null;
        });
  }

  @override
  Stream<List<SecurityDepositAttempt>> watchTenantAttempts(String leaseId) {
    final uid = authenticatedUid;
    return _firestore
        .collection('securityDepositAttempts')
        .where('tenantId', isEqualTo: uid)
        .where('leaseId', isEqualTo: leaseId)
        .orderBy('submittedAt', descending: true)
        .snapshots()
        .map((snapshot) {
          _requireSameAccount(uid);
          return snapshot.docs
              .map(SecurityDepositAttempt.fromDocument)
              .toList(growable: false);
        });
  }

  @override
  Stream<List<SecurityDepositSummary>> watchLandlordDeposits() {
    final uid = authenticatedUid;
    return _firestore
        .collection('securityDeposits')
        .where('landlordId', isEqualTo: uid)
        .orderBy('createdAt', descending: true)
        .snapshots()
        .map((snapshot) {
          _requireSameAccount(uid);
          return snapshot.docs
              .map(
                (document) => SecurityDepositSummary.fromMap(document.data()),
              )
              .toList(growable: false);
        });
  }

  @override
  Stream<List<SecurityDepositAttempt>> watchPendingLandlordAttempts() {
    final uid = authenticatedUid;
    return _firestore
        .collection('securityDepositAttempts')
        .where('landlordId', isEqualTo: uid)
        .where('status', isEqualTo: 'pending_verification')
        .orderBy('submittedAt')
        .snapshots()
        .map((snapshot) {
          _requireSameAccount(uid);
          return snapshot.docs
              .map(SecurityDepositAttempt.fromDocument)
              .toList(growable: false);
        });
  }

  void _requireSameAccount(String uid) {
    if (_auth.currentUser?.uid != uid) {
      throw StateError('The authenticated account changed.');
    }
  }

  @override
  Future<PreparedSecurityDepositUpload> prepareProofUpload({
    required String leaseId,
    required String idempotencyKey,
    required String format,
    required int bytes,
  }) async {
    final result = await _functions
        .httpsCallable('prepareSecurityDepositProofUpload')
        .call<Map<String, dynamic>>({
          'leaseId': leaseId,
          'idempotencyKey': idempotencyKey,
          'recipientNameConfirmed': true,
          'format': format,
          'bytes': bytes,
        });
    final data = result.data;
    final intentId = data['uploadIntentId'];
    final uploadUrl = data['uploadUrl'];
    final token = data['uploadToken'];
    final uri = uploadUrl is String ? Uri.tryParse(uploadUrl) : null;
    if (intentId is! String ||
        intentId.isEmpty ||
        uri == null ||
        uri.host.isEmpty ||
        token is! String ||
        token.isEmpty ||
        !_isAllowedUploadUri(uri)) {
      throw const FormatException(
        'The upload service returned an invalid permission.',
      );
    }
    return PreparedSecurityDepositUpload(
      uploadIntentId: intentId,
      uploadUri: uri,
      uploadToken: token,
    );
  }

  @override
  Future<void> uploadProof({
    required PreparedSecurityDepositUpload permission,
    required Uint8List bytes,
    required String format,
  }) async {
    if (bytes.isEmpty || bytes.length > maxSecurityDepositProofBytes) {
      throw ArgumentError.value(
        bytes.length,
        'bytes',
        'Proof image is too large.',
      );
    }
    final mimeType = switch (format.toLowerCase()) {
      'jpg' || 'jpeg' => 'image/jpeg',
      'png' => 'image/png',
      'webp' => 'image/webp',
      _ => throw ArgumentError.value(
        format,
        'format',
        'Unsupported image type.',
      ),
    };
    final response = await _httpClient.post(
      permission.uploadUri,
      headers: {
        'Authorization': 'Bearer ${permission.uploadToken}',
        'Content-Type': mimeType,
      },
      body: bytes,
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('Proof upload failed. Please choose the image again.');
    }
    final body = jsonDecode(response.body);
    if (body is! Map ||
        body['success'] != true ||
        body['uploadIntentId'] != permission.uploadIntentId) {
      throw const FormatException('The proof upload response is invalid.');
    }
  }

  @override
  Future<Map<String, dynamic>> submit({
    required String leaseId,
    required String uploadIntentId,
    required String idempotencyKey,
    required int amountPaise,
    required String transactionRef,
  }) async {
    final result = await _functions
        .httpsCallable('submitSecurityDepositPayment')
        .call<Map<String, dynamic>>({
          'leaseId': leaseId,
          'uploadIntentId': uploadIntentId,
          'idempotencyKey': idempotencyKey,
          'amountPaise': amountPaise,
          'transactionRef': transactionRef.trim(),
        });
    return result.data;
  }

  @override
  Future<void> review({
    required String attemptId,
    required String decision,
    String? rejectionReason,
  }) async {
    final payload = <String, Object?>{
      'attemptId': attemptId,
      'decision': decision,
      if (decision == 'reject') 'rejectionReason': rejectionReason?.trim(),
    };
    await _functions
        .httpsCallable('reviewSecurityDepositPayment')
        .call<Map<String, dynamic>>(payload);
  }

  static bool _isAllowedUploadUri(Uri uri) {
    if (uri.scheme == 'https' && uri.host.isNotEmpty) return true;
    return uri.scheme == 'http' &&
        (uri.host == 'localhost' || uri.host == '127.0.0.1');
  }
}
