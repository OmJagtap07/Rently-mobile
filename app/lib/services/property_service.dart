import 'backend.dart';

import 'dart:async';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../models/property_address.dart';
import '../models/tenant_join_application.dart';
import 'monthly_billing_repository.dart';
import 'property_payment_details.dart';

const propertyTypes = ['Apartment', 'House', 'PG'];
const propertyAmenities = [
  'Parking',
  '24/7 Water',
  'Lift',
  'Power Backup',
  'Security',
  'Wi-Fi',
];

abstract interface class PropertyCreationRepository {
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
  });
}

class PropertyService
    implements MonthlyBillingRepository, PropertyCreationRepository {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseFunctions _functions = FirebaseFunctions.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;

  String? get currentUid => _auth.currentUser?.uid;

  // ───────────────────────── LANDLORD: PROPERTIES ─────────────────────────

  /// Generates an 8-character uppercase alphanumeric join code.
  String _generateJoinCode() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final rnd = Random();
    return List.generate(8, (index) => chars[rnd.nextInt(chars.length)]).join();
  }

  /// Create a new property under the landlord.
  @override
  Future<String> createProperty({
    required String name,
    required PropertyAddress propertyAddress,
    required String upiId,
    required String upiQrImageUrl,
    required String upiDisplayName,
    String propertyType = 'Apartment',
    String description = '',
    List<String> amenities = const [],
    List<String> photoUrls = const [],
    String? googleMapsLink,
  }) async {
    final uid = currentUid;
    if (uid == null) throw Exception('User not authenticated');
    final addressErrors = propertyAddressErrors(propertyAddress);
    final nameError = validatePropertyName(name);
    final mapsLinkError = validateGoogleMapsLink(googleMapsLink);
    if (nameError != null ||
        addressErrors.isNotEmpty ||
        mapsLinkError != null) {
      throw ArgumentError(
        [
          nameError,
          ...addressErrors,
          mapsLinkError,
        ].whereType<String>().join(' '),
      );
    }
    validatePropertyUpiDetails(
      upiId: upiId,
      upiQrImageUrl: upiQrImageUrl,
      upiDisplayName: upiDisplayName,
    );
    if (!propertyTypes.contains(propertyType)) {
      throw ArgumentError.value(propertyType, 'propertyType');
    }
    if (description.trim().length > 500) {
      throw ArgumentError('Use 500 characters or fewer for the description.');
    }
    if (amenities.length > propertyAmenities.length ||
        amenities.toSet().length != amenities.length ||
        amenities.any((amenity) => !propertyAmenities.contains(amenity))) {
      throw ArgumentError('The selected amenities are invalid.');
    }
    if (photoUrls.length > 10 ||
        photoUrls.any((url) {
          final uri = Uri.tryParse(url);
          return uri == null ||
              uri.scheme != 'https' ||
              uri.host != 'res.cloudinary.com' ||
              !uri.path.contains('/image/upload/');
        })) {
      throw ArgumentError('The selected property photos are invalid.');
    }

    final joinCode = _generateJoinCode();
    final docRef = _firestore.collection('properties').doc();
    final now = FieldValue.serverTimestamp();

    await docRef.set({
      'landlordId': uid,
      'name': name.trim(),
      'propertyType': propertyType,
      'address': propertyAddress.formatted,
      ...propertyAddress.toMap(),
      'description': description.trim(),
      'amenities': List<String>.from(amenities),
      'photoUrls': List<String>.from(photoUrls),
      'googleMapsLink': googleMapsLink?.trim().isEmpty ?? true
          ? null
          : googleMapsLink!.trim(),
      'upiId': upiId.trim(),
      'upiQrImageUrl': normalizeUpiQrImageUrl(upiQrImageUrl),
      'upiDisplayName': upiDisplayName.trim(),
      'joinCode': joinCode,
      'status': 'active',
      'financialRevision': 0,
      'createdAt': now,
      'updatedAt': now,
    });

    return docRef.id;
  }

  Future<void> updatePropertyUpiDetails({
    required String propertyId,
    required String upiId,
    required String? upiQrImageUrl,
    required String upiDisplayName,
  }) async {
    final uid = currentUid;
    if (uid == null) throw Exception('User not authenticated');
    final errors = [
      validateUpiId(upiId),
      if (upiQrImageUrl?.trim().isNotEmpty == true)
        validateUpiQrImageUrl(upiQrImageUrl),
      validateUpiDisplayName(upiDisplayName),
    ].whereType<String>().toList(growable: false);
    if (errors.isNotEmpty) throw ArgumentError(errors.join(' '));

    await _firestore.collection('properties').doc(propertyId).update({
      'upiId': upiId.trim(),
      'upiQrImageUrl': upiQrImageUrl?.trim().isEmpty ?? true
          ? FieldValue.delete()
          : normalizeUpiQrImageUrl(upiQrImageUrl!),
      'upiDisplayName': upiDisplayName.trim(),
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  /// Stream of all active/managed properties for the specified landlord.
  Stream<QuerySnapshot<Map<String, dynamic>>> getLandlordPropertiesStream({
    String? landlordId,
  }) {
    final uid = landlordId ?? currentUid;
    if (uid == null || uid.trim().isEmpty) {
      return Stream.error(
        StateError('Cannot load properties without a landlord ID.'),
      );
    }

    return _firestore
        .collection('properties')
        .where('landlordId', isEqualTo: uid.trim())
        .snapshots(includeMetadataChanges: true);
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> getLandlordUnitsStream() {
    final uid = currentUid;
    if (uid == null) return const Stream.empty();

    return _firestore
        .collection('units')
        .where('landlordId', isEqualTo: uid)
        .snapshots();
  }

  // ───────────────────────── LANDLORD: UNITS ─────────────────────────

  /// Create a new unit inside a property.
  Future<String> createUnit({
    required String propertyId,
    required String roomNumber,
    required int baseRentRupees,
    required int securityDepositRequiredPaise,
  }) async {
    final uid = currentUid;
    if (uid == null) throw Exception('User not authenticated');
    if (securityDepositRequiredPaise < 0) {
      throw ArgumentError.value(
        securityDepositRequiredPaise,
        'securityDepositRequiredPaise',
        'Must not be negative.',
      );
    }

    final unitRef = _firestore.collection('units').doc();
    final now = FieldValue.serverTimestamp();

    await unitRef.set({
      'propertyId': propertyId,
      'landlordId': uid,
      'roomNumber': roomNumber.trim(),
      'baseRent': baseRentRupees * 100, // stored in paise
      'securityDepositRequiredPaise': securityDepositRequiredPaise,
      'status': 'vacant',
      'createdAt': now,
      'updatedAt': now,
    });

    return unitRef.id;
  }

  /// Stream of all units belonging to a specific property.
  Stream<QuerySnapshot<Map<String, dynamic>>> getPropertyUnitsStream(
    String propertyId,
  ) {
    final uid = currentUid;
    if (uid == null) return const Stream.empty();

    return _firestore
        .collection('units')
        .where('landlordId', isEqualTo: uid)
        .where('propertyId', isEqualTo: propertyId)
        .snapshots();
  }

  // ───────────────────────── LANDLORD: JOIN REQUESTS ─────────────────────────

  /// Stream of pending join requests for this landlord.
  Stream<QuerySnapshot<Map<String, dynamic>>> getPendingJoinRequestsStream() {
    final uid = currentUid;
    if (uid == null) return const Stream.empty();

    return _firestore
        .collection('joinRequests')
        .where('landlordId', isEqualTo: uid)
        .where('status', isEqualTo: 'pending')
        .snapshots();
  }

  /// Accept a join request by assigning a unit and creating a lease via Cloud Function.
  Future<void> acceptJoinRequest({
    required String joinRequestId,
    required String unitId,
    required int securityDepositRequiredPaise,
    String? joiningDate,
  }) async {
    final callable = _functions.backendCallable('acceptJoinRequest');
    await callable.call({
      'joinRequestId': joinRequestId,
      'unitId': unitId,
      'securityDepositRequiredPaise': securityDepositRequiredPaise,
      if (joiningDate case final value?) 'joiningDate': value,
    });
  }

  Future<void> updateLeaseRentDueDay({
    required String leaseId,
    required int rentDueDay,
  }) async {
    if (leaseId.trim().isEmpty || rentDueDay < 1 || rentDueDay > 31) {
      throw ArgumentError(
        'A lease ID and rent due day from 1 through 31 are required.',
      );
    }
    final result = await _functions
        .backendCallable('updateLeaseRentDueDay')
        .call({'leaseId': leaseId, 'rentDueDay': rentDueDay});
    final data = result.data;
    if (data is! Map ||
        data['success'] != true ||
        data['rentDueDay'] != rentDueDay) {
      throw StateError('updateLeaseRentDueDay returned an invalid response.');
    }
  }

  /// Reject a join request directly via Firestore client (allowed by security rules).
  Future<void> rejectJoinRequest(String joinRequestId) async {
    final uid = currentUid;
    if (uid == null) throw Exception('User not authenticated');

    final now = FieldValue.serverTimestamp();
    await _firestore.collection('joinRequests').doc(joinRequestId).update({
      'status': 'rejected',
      'respondedAt': now,
      'respondedBy': uid,
      'updatedAt': now,
    });
  }

  // ───────────────────────── PHASE 4: LEASE & TENANT HISTORY ─────────────────────────

  /// End an active tenancy via Cloud Function.
  Future<void> endLease({
    required String leaseId,
    required String endDate,
    String? endReason,
  }) async {
    final callable = _functions.backendCallable('endLease');
    await callable.call({
      'leaseId': leaseId,
      'endDate': endDate,
      if (endReason != null && endReason.trim().isNotEmpty)
        'endReason': endReason.trim(),
    });
  }

  /// Stream of landlord's leases (optionally filtered by status: 'active' or 'ended').
  Stream<QuerySnapshot<Map<String, dynamic>>> getLandlordLeasesStream({
    String? status,
  }) {
    final uid = currentUid;
    if (uid == null) return const Stream.empty();

    Query<Map<String, dynamic>> query = _firestore
        .collection('leases')
        .where('landlordId', isEqualTo: uid);

    if (status != null) {
      query = query.where('status', isEqualTo: status);
    }

    return query.snapshots();
  }

  @override
  Stream<List<BillingLease>> watchLandlordLeases() {
    return getLandlordLeasesStream().map(
      (snapshot) => snapshot.docs
          .map((doc) => BillingLease.fromMap(doc.id, doc.data()))
          .toList(),
    );
  }

  @override
  Stream<Map<String, RentChargeRecord>> watchChargesForMonth(
    String billingMonth,
  ) {
    final uid = currentUid;
    if (uid == null) return const Stream.empty();

    return _firestore
        .collection('rentCharges')
        .where('landlordId', isEqualTo: uid)
        .where('billingMonth', isEqualTo: billingMonth)
        .snapshots()
        .map(
          (snapshot) => {
            for (final doc in snapshot.docs)
              doc.data()['leaseId'] as String: RentChargeRecord.fromMap(
                doc.id,
                doc.data(),
              ),
          },
        );
  }

  @override
  Future<String> saveDraft({
    required BillingLease lease,
    required String billingMonth,
    required List<BillingLineItem> lineItems,
    required Timestamp? expectedUpdatedAt,
  }) async {
    if (currentUid == null) throw Exception('User not authenticated');
    if (!RegExp(r'^(0[0-9]{3}|[1-9][0-9]{3})-(0[1-9]|1[0-2])$')
        .hasMatch(billingMonth)) {
      throw ArgumentError.value(billingMonth, 'billingMonth');
    }

    calculateSubtotal(lineItems);
    final callable = _functions.backendCallable('saveRentChargeDraft');
    try {
      final result = await callable.call({
        'leaseId': lease.id,
        'billingMonth': billingMonth,
        'lineItems': lineItems.map((item) => item.toMap()).toList(),
        'expectedUpdatedAt': expectedUpdatedAt == null
            ? null
            : {
                'seconds': expectedUpdatedAt.seconds,
                'nanoseconds': expectedUpdatedAt.nanoseconds,
              },
      });
      final data = result.data;
      if (data is! Map || data['rentChargeId'] is! String) {
        throw StateError('saveRentChargeDraft returned an invalid response.');
      }
      return data['rentChargeId'] as String;
    } on FirebaseFunctionsException catch (error) {
      final message = switch (error.code) {
        'failed-precondition'
            when error.message?.contains('changed since it was opened') ==
                true =>
          'This draft changed since it was opened. Reload it before saving.',
        'failed-precondition' =>
          error.message ?? 'The draft cannot be saved in its current state.',
        'permission-denied' =>
          'You are not authorized to save this rent-charge draft.',
        'invalid-argument' =>
          error.message ?? 'The draft contains invalid data.',
        _ => error.message ?? 'The draft could not be saved.',
      };
      throw StateError(message);
    }
  }

  @override
  Future<FinalizedRentCharge> finalize(String rentChargeId) async {
    final result = await _functions.backendCallable('finalizeRentCharge').call({
      'rentChargeId': rentChargeId,
    });
    final data = Map<String, dynamic>.from(result.data as Map);
    final total = data['total'];
    final dueDate = data['dueDate'];
    if (total is! int || dueDate is! String) {
      throw StateError('finalizeRentCharge returned an invalid response.');
    }
    return FinalizedRentCharge(total: total, dueDate: dueDate);
  }

  @override
  int calculateSubtotal(List<BillingLineItem> lineItems) {
    if (lineItems.isEmpty || lineItems.length > 10) {
      throw ArgumentError('A bill must have between one and ten line items.');
    }
    final allowedTypes = {'rent', 'electricity', 'maintenance', 'other'};
    var rentCount = 0;
    var subtotal = 0;
    for (final item in lineItems) {
      if (!allowedTypes.contains(item.type) ||
          item.label.trim().isEmpty ||
          item.amount < 0 ||
          item.amount > 9007199254740991) {
        throw ArgumentError('The bill contains an invalid line item.');
      }
      if (item.type == 'rent') rentCount++;
      subtotal += item.amount;
      if (subtotal > 9007199254740991) {
        throw ArgumentError('The bill total exceeds the supported range.');
      }
    }
    if (rentCount != 1) {
      throw ArgumentError('A bill must contain exactly one rent line item.');
    }
    return subtotal;
  }

  /// Stream of room tenancy history (active and past leases for a specific room).
  Stream<QuerySnapshot<Map<String, dynamic>>> getUnitLeasesStream(
    String unitId,
  ) {
    final uid = currentUid;
    if (uid == null) return const Stream.empty();

    return _firestore
        .collection('leases')
        .where('landlordId', isEqualTo: uid)
        .where('unitId', isEqualTo: unitId)
        .snapshots();
  }

  /// Stream of all leases belonging to the tenant (active and past).
  Stream<QuerySnapshot<Map<String, dynamic>>> getTenantLeasesStream() {
    final uid = currentUid;
    if (uid == null) return const Stream.empty();

    return _firestore
        .collection('leases')
        .where('tenantId', isEqualTo: uid)
        .snapshots();
  }

  // ───────────────────────── TENANT: JOIN & LEASE ─────────────────────────

  /// Resolve a join code to get preview information about a property.
  Future<Map<String, dynamic>> resolveJoinCode(String joinCode) async {
    final callable = _functions.backendCallable('resolveJoinCode');
    final result = await callable.call({'joinCode': joinCode.trim()});
    return Map<String, dynamic>.from(result.data as Map);
  }

  /// Submit a join request to an active property.
  Future<String> submitJoinRequest({
    required String propertyId,
    String? message,
    TenantJoinApplication? application,
  }) async {
    final callable = _functions.backendCallable('createJoinRequest');
    final result = await callable.call({
      'propertyId': propertyId,
      if ((application?.message ?? message)?.trim().isNotEmpty == true)
        'message': (application?.message ?? message)!.trim(),
      if (application != null)
        'applicationDetails': application.toCallableDetails(),
    });
    final data = Map<String, dynamic>.from(result.data as Map);
    return data['joinRequestId'] as String;
  }

  /// Stream of join requests submitted by the current tenant.
  Stream<QuerySnapshot<Map<String, dynamic>>> getTenantJoinRequestsStream() {
    final uid = currentUid;
    if (uid == null) return const Stream.empty();

    return _firestore
        .collection('joinRequests')
        .where('tenantId', isEqualTo: uid)
        .snapshots();
  }

  /// Polls a secure server-derived availability result for a pending request.
  Stream<bool> watchPendingRequestAvailability(String propertyId) {
    var requestInProgress = false;
    late Timer timer;

    Future<void> refreshAvailability(StreamController<bool> controller) async {
      if (requestInProgress) return;
      requestInProgress = true;
      try {
        final callable = _functions.backendCallable(
          'getPendingRequestAvailability',
        );
        final result = await callable.call({'propertyId': propertyId});
        final data = Map<String, dynamic>.from(result.data as Map);
        if (!controller.isClosed) {
          controller.add(data['hasVacantUnits'] as bool);
        }
      } catch (error, stackTrace) {
        if (!controller.isClosed) {
          controller.addError(error, stackTrace);
        }
      } finally {
        requestInProgress = false;
      }
    }

    late StreamController<bool> controller;
    controller = StreamController<bool>(
      onListen: () {
        unawaited(refreshAvailability(controller));
        timer = Timer.periodic(
          const Duration(seconds: 15),
          (_) => unawaited(refreshAvailability(controller)),
        );
      },
      onCancel: () => timer.cancel(),
    );
    return controller.stream;
  }

  /// Fetch details of a lease document.
  Future<DocumentSnapshot<Map<String, dynamic>>> getLease(
    String leaseId,
  ) async {
    return await _firestore.collection('leases').doc(leaseId).get();
  }

  /// Fetch details of a unit document.
  Future<DocumentSnapshot<Map<String, dynamic>>> getUnit(String unitId) async {
    return await _firestore.collection('units').doc(unitId).get();
  }

  /// Fetch details of a property document.
  Future<DocumentSnapshot<Map<String, dynamic>>> getProperty(
    String propertyId,
  ) async {
    return await _firestore.collection('properties').doc(propertyId).get();
  }
}
