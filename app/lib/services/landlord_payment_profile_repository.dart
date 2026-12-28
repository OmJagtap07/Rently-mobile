import 'backend.dart';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../models/landlord_profile.dart';

abstract interface class LandlordPaymentProfileRepository {
  Stream<LandlordProfile?> watchLandlordProfile(String landlordId);

  Stream<LandlordPaymentProfile?> watchPropertyPaymentProfile(
    String propertyId,
  );

  Future<String> fetchLandlordContactForTenant(String propertyId);

  Future<void> savePaymentDetails({
    required String landlordId,
    required String upiId,
    required String upiPayeeName,
  });
}

class FirebaseLandlordPaymentProfileRepository
    implements LandlordPaymentProfileRepository {
  FirebaseLandlordPaymentProfileRepository({
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
    FirebaseFunctions? functions,
  }) : _firestore = firestore ?? FirebaseFirestore.instance,
       _auth = auth ?? FirebaseAuth.instance,
       _functions = functions ?? FirebaseFunctions.instance;

  final FirebaseFirestore _firestore;
  final FirebaseAuth _auth;
  final FirebaseFunctions _functions;

  String _requireCurrentLandlord(String landlordId) {
    final uid = _auth.currentUser?.uid;
    if (uid == null || uid.isEmpty || uid != landlordId) {
      throw StateError('Sign in as this landlord to manage payment details.');
    }
    return uid;
  }

  @override
  Stream<LandlordProfile?> watchLandlordProfile(String landlordId) {
    final uid = _requireCurrentLandlord(landlordId);
    return _firestore.collection('users').doc(uid).snapshots().map((snapshot) {
      if (!snapshot.exists) {
        throw StateError('The landlord profile could not be found.');
      }
      return LandlordProfile.fromMap(uid, snapshot.data()!);
    });
  }

  @override
  Stream<LandlordPaymentProfile?> watchPropertyPaymentProfile(
    String propertyId,
  ) {
    return _firestore
        .collection('properties')
        .doc(propertyId)
        .snapshots()
        .asyncExpand((propertySnapshot) {
          if (!propertySnapshot.exists) {
            return Stream<LandlordPaymentProfile?>.error(
              StateError('The property for this bill is unavailable.'),
            );
          }
          final landlordId = propertySnapshot.data()?['landlordId'];
          if (landlordId is! String || landlordId.trim().isEmpty) {
            return Stream<LandlordPaymentProfile?>.error(
              const FormatException('Property landlord details are invalid.'),
            );
          }
          return _firestore
              .collection('landlordPaymentProfiles')
              .doc(landlordId)
              .snapshots()
              .map((paymentSnapshot) {
                if (!paymentSnapshot.exists) return null;
                final data = paymentSnapshot.data()!;
                if (data['landlordId'] != landlordId) {
                  throw const FormatException(
                    'Landlord payment profile ownership is invalid.',
                  );
                }
                return LandlordPaymentProfile.fromMap(landlordId, data);
              });
        });
  }

  @override
  Future<String> fetchLandlordContactForTenant(String propertyId) async {
    final result = await _functions
        .backendCallable('getLandlordContactForTenant')
        .call<Map<String, dynamic>>({'propertyId': propertyId});
    final phone = result.data['phone'];
    if (phone is! String || phone.trim().isEmpty) {
      throw const FormatException(
        'The landlord onboarding phone number is unavailable.',
      );
    }
    return phone.trim();
  }

  @override
  Future<void> savePaymentDetails({
    required String landlordId,
    required String upiId,
    required String upiPayeeName,
  }) async {
    final uid = _requireCurrentLandlord(landlordId);
    final normalizedId = upiId.trim();
    final normalizedName = upiPayeeName.trim();
    if (normalizedId.isEmpty && normalizedName.isEmpty) {
      // Empty values clear payment details without leaving a partial record.
    } else {
      final errors = [
        validateLandlordUpiId(normalizedId),
        validateUpiPayeeName(normalizedName),
      ].whereType<String>().toList(growable: false);
      if (errors.isNotEmpty) throw ArgumentError(errors.join(' '));
    }

    final timestamp = FieldValue.serverTimestamp();
    final batch = _firestore.batch();
    batch.update(_firestore.collection('users').doc(uid), {
      'upiId': normalizedId,
      'upiPayeeName': normalizedName,
      'updatedAt': timestamp,
    });
    batch.set(_firestore.collection('landlordPaymentProfiles').doc(uid), {
      'landlordId': uid,
      'upiId': normalizedId,
      'upiPayeeName': normalizedName,
      'updatedAt': timestamp,
    });
    await batch.commit();
  }
}
