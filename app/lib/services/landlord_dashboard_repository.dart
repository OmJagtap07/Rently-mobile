import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/property_address.dart';

class LandlordDashboardProperty {
  const LandlordDashboardProperty({
    required this.id,
    required this.name,
    required this.address,
    required this.joinCode,
    required this.financialRevision,
    required this.data,
  });

  final String id;
  final String? name;
  final String? address;
  final String? joinCode;
  final int? financialRevision;
  final Map<String, dynamic> data;
}

class LandlordDashboardPaymentActivity {
  const LandlordDashboardPaymentActivity({
    required this.id,
    required this.amountPaise,
    required this.status,
    required this.submittedAt,
    this.propertyId,
    this.propertyName,
  });

  final String id;
  final int amountPaise;
  final String status;
  final DateTime submittedAt;
  final String? propertyId;
  final String? propertyName;
}

class LandlordDashboardLiveData {
  const LandlordDashboardLiveData({
    required this.properties,
    required this.totalUnits,
    required this.occupiedUnits,
    required this.pendingPaymentCount,
    required this.recentPayments,
  });

  final List<LandlordDashboardProperty> properties;
  final int totalUnits;
  final int occupiedUnits;
  final int pendingPaymentCount;
  final List<LandlordDashboardPaymentActivity> recentPayments;

  List<String> get propertyIds =>
      List.unmodifiable(properties.map((property) => property.id));

  String get financialRevisionKey => properties
      .map((property) => '${property.id}:${property.financialRevision ?? '-'}')
      .join('|');

  factory LandlordDashboardLiveData.fromSnapshots({
    required String landlordId,
    required QuerySnapshot<Map<String, dynamic>> propertySnapshot,
    required QuerySnapshot<Map<String, dynamic>> unitSnapshot,
    required QuerySnapshot<Map<String, dynamic>> pendingPaymentSnapshot,
    required QuerySnapshot<Map<String, dynamic>> recentPaymentSnapshot,
  }) {
    final properties = propertySnapshot.docs
        .map((document) {
          final data = document.data();
          if (data['landlordId'] != landlordId) {
            throw const FormatException(
              'A property snapshot did not match the authenticated landlord.',
            );
          }
          final rawName = data['name'];
          final rawAddress = data['address'];
          final address = displayPropertyAddress(data);
          final rawJoinCode = data['joinCode'];
          final rawRevision = data['financialRevision'];
          if ((rawName != null && rawName is! String) ||
              (rawAddress != null && rawAddress is! String) ||
              (rawJoinCode != null && rawJoinCode is! String) ||
              (rawRevision != null && rawRevision is! int)) {
            throw const FormatException(
              'A property snapshot contains invalid dashboard fields.',
            );
          }
          return LandlordDashboardProperty(
            id: document.id,
            name: (rawName as String?)?.trim().isNotEmpty == true
                ? (rawName as String).trim()
                : null,
            address: address.isNotEmpty ? address : null,
            joinCode: (rawJoinCode as String?)?.trim().isNotEmpty == true
                ? (rawJoinCode as String).trim()
                : null,
            financialRevision: rawRevision as int?,
            data: Map<String, dynamic>.unmodifiable(data),
          );
        })
        .toList(growable: false);
    final propertyIds = properties.map((property) => property.id).toSet();
    final propertyNames = {
      for (final property in properties)
        if (property.name != null) property.id: property.name!,
    };

    var occupiedUnits = 0;
    for (final document in unitSnapshot.docs) {
      final data = document.data();
      final status = data['status'];
      if (data['landlordId'] != landlordId ||
          data['propertyId'] is! String ||
          !propertyIds.contains(data['propertyId']) ||
          (status != 'vacant' && status != 'occupied')) {
        throw const FormatException(
          'A unit snapshot contains invalid ownership or status data.',
        );
      }
      if (status == 'occupied') occupiedUnits++;
    }

    for (final document in pendingPaymentSnapshot.docs) {
      final payment = document.data();
      if (payment['landlordId'] != landlordId ||
          payment['status'] != 'pending_verification') {
        throw const FormatException(
          'A pending payment snapshot contains an invalid payment.',
        );
      }
    }

    final recentPayments = recentPaymentSnapshot.docs
        .map((document) {
          final payment = document.data();
          final amount = payment['amountDue'];
          final status = payment['status'];
          final submittedAt = payment['submittedAt'];
          final propertyId = payment['propertyId'];
          if (payment['landlordId'] != landlordId ||
              amount is! int ||
              amount < 0 ||
              amount > 9007199254740991 ||
              status is! String ||
              !const {
                'pending_verification',
                'verified',
                'rejected',
              }.contains(status) ||
              submittedAt is! Timestamp ||
              (propertyId != null &&
                  (propertyId is! String || propertyId.trim().isEmpty))) {
            throw const FormatException(
              'A recent payment snapshot contains invalid activity data.',
            );
          }
          final propertyName = propertyId is String
              ? propertyNames[propertyId]
              : null;
          return LandlordDashboardPaymentActivity(
            id: document.id,
            amountPaise: amount,
            status: status,
            submittedAt: submittedAt.toDate(),
            propertyId: propertyId as String?,
            propertyName: propertyName,
          );
        })
        .toList(growable: false);

    return LandlordDashboardLiveData(
      properties: List.unmodifiable(properties),
      totalUnits: unitSnapshot.docs.length,
      occupiedUnits: occupiedUnits,
      pendingPaymentCount: pendingPaymentSnapshot.docs.length,
      recentPayments: List.unmodifiable(recentPayments),
    );
  }
}

abstract interface class LandlordDashboardRepository {
  Stream<LandlordDashboardLiveData> watchOverview(String landlordId);
}

class FirebaseLandlordDashboardRepository
    implements LandlordDashboardRepository {
  FirebaseLandlordDashboardRepository({FirebaseFirestore? firestore})
    : _firestore = firestore ?? FirebaseFirestore.instance;

  final FirebaseFirestore _firestore;

  @override
  Stream<LandlordDashboardLiveData> watchOverview(String landlordId) {
    if (landlordId.trim().isEmpty) {
      throw ArgumentError.value(landlordId, 'landlordId');
    }

    final ownedProperties = _firestore
        .collection('properties')
        .where('landlordId', isEqualTo: landlordId);
    final ownedUnits = _firestore
        .collection('units')
        .where('landlordId', isEqualTo: landlordId);
    final ownedPayments = _firestore
        .collection('payments')
        .where('landlordId', isEqualTo: landlordId);
    QuerySnapshot<Map<String, dynamic>>? properties;
    QuerySnapshot<Map<String, dynamic>>? units;
    QuerySnapshot<Map<String, dynamic>>? pendingPayments;
    QuerySnapshot<Map<String, dynamic>>? recentPayments;

    late final StreamController<LandlordDashboardLiveData> controller;
    final subscriptions =
        <StreamSubscription<QuerySnapshot<Map<String, dynamic>>>>[];

    void publishIfReady() {
      if (controller.isClosed ||
          properties == null ||
          units == null ||
          pendingPayments == null ||
          recentPayments == null) {
        return;
      }
      try {
        final overview = LandlordDashboardLiveData.fromSnapshots(
          landlordId: landlordId,
          propertySnapshot: properties!,
          unitSnapshot: units!,
          pendingPaymentSnapshot: pendingPayments!,
          recentPaymentSnapshot: recentPayments!,
        );
        controller.add(overview);
      } catch (error, stackTrace) {
        controller.addError(error, stackTrace);
      }
    }

    controller = StreamController<LandlordDashboardLiveData>(
      onListen: () {
        void listenQuery(
          Query<Map<String, dynamic>> query,
          void Function(QuerySnapshot<Map<String, dynamic>> value) onData,
        ) {
          subscriptions.add(
            query.snapshots().listen(
              (value) {
                onData(value);
                publishIfReady();
              },
              onError: (Object error, StackTrace stackTrace) {
                if (!controller.isClosed) {
                  controller.addError(error, stackTrace);
                }
              },
            ),
          );
        }

        listenQuery(ownedProperties, (value) {
          properties = value;
        });
        listenQuery(ownedUnits, (value) {
          units = value;
        });
        listenQuery(
          ownedPayments.where('status', isEqualTo: 'pending_verification'),
          (value) => pendingPayments = value,
        );
        listenQuery(
          ownedPayments.orderBy('submittedAt', descending: true).limit(5),
          (value) => recentPayments = value,
        );
      },
      onCancel: () async {
        await Future.wait(
          subscriptions.map((subscription) => subscription.cancel()),
        );
      },
    );
    return controller.stream;
  }
}
