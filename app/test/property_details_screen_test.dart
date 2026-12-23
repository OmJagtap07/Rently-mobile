// ignore_for_file: depend_on_referenced_packages

import 'dart:async';

import 'package:app/dashboards/landlord/property_details_screen.dart';
import 'package:app/dashboards/landlord_dashboard_screen.dart';
import 'package:cloud_firestore_platform_interface/cloud_firestore_platform_interface.dart'
    as firestore_platform;
import 'package:firebase_auth_platform_interface/firebase_auth_platform_interface.dart'
    as auth_platform;
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart'
    as firebase_core_test;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _LeaseRecord {
  final String id;
  final Map<String, dynamic> data;

  const _LeaseRecord(this.id, this.data);
}

class _TestFirestorePlatform
    extends firestore_platform.FirebaseFirestorePlatform {
  final List<_LeaseRecord> leases;
  final List<_LeaseRecord> units;
  final List<_LeaseRecord> charges;
  final List<_LeaseRecord> properties;
  final List<_LeaseRecord> payments;
  final Set<String> blockedCollections = {};
  final List<StreamController<firestore_platform.QuerySnapshotPlatform>>
  blockedControllers = [];
  bool propertiesFromCache = false;
  final List<bool> propertiesMetadataChangesRequests = [];

  _TestFirestorePlatform(
    FirebaseApp app, {
    required this.leases,
    required this.units,
    required this.charges,
    required this.properties,
    required this.payments,
  }) : super(appInstance: app);

  @override
  firestore_platform.FirebaseFirestorePlatform delegateFor({
    required FirebaseApp app,
    required String databaseId,
  }) => this;

  @override
  firestore_platform.CollectionReferencePlatform collection(
    String collectionPath,
  ) => _TestCollection(this, collectionPath);

  @override
  firestore_platform.DocumentReferencePlatform doc(String documentPath) {
    final pathParts = documentPath.split('/');
    final recordId = pathParts.last;
    final record = pathParts.first == 'units'
        ? _findRecord(units, recordId)
        : _findRecord(leases, recordId);
    return _TestDocumentReference(this, documentPath, record?.data);
  }

  _LeaseRecord? _findRecord(List<_LeaseRecord> records, String id) {
    for (final record in records) {
      if (record.id == id) return record;
    }
    return null;
  }

  List<_LeaseRecord> recordsFor(String collectionPath) {
    return switch (collectionPath) {
      'units' => units,
      'rentCharges' => charges,
      'properties' => properties,
      'payments' => payments,
      _ => leases,
    };
  }

  Future<void> releaseBlockedCollections() async {
    blockedCollections.clear();
    await Future.wait(
      blockedControllers.map((controller) => controller.close()),
    );
    blockedControllers.clear();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestCollection extends firestore_platform.CollectionReferencePlatform {
  _TestCollection(super.firestore, super.path) {
    parameters['where'] = <List<dynamic>>[];
  }

  @override
  firestore_platform.DocumentReferencePlatform doc([String? documentPath]) {
    return firestore.doc('$path/${documentPath ?? 'generated'}');
  }

  @override
  firestore_platform.QueryPlatform where(List<List<dynamic>> conditions) {
    return _TestQuery(firestore, path, conditions);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestQuery extends firestore_platform.QueryPlatform {
  final String collectionPath;

  _TestQuery(
    firestore_platform.FirebaseFirestorePlatform firestore,
    this.collectionPath,
    List<List<dynamic>> conditions,
  ) : super(firestore, {'where': conditions}) {
    parameters['orderBy'] = <List<dynamic>>[];
  }

  @override
  bool get isCollectionGroupQuery => false;

  @override
  firestore_platform.QueryPlatform where(List<List<dynamic>> conditions) {
    return _TestQuery(firestore, collectionPath, [
      ...parameters['where'] as List<List<dynamic>>,
      ...conditions,
    ]);
  }

  @override
  firestore_platform.QueryPlatform orderBy(Iterable<List<dynamic>> orders) =>
      this;

  @override
  firestore_platform.QueryPlatform limit(int limit) => this;

  @override
  Stream<firestore_platform.QuerySnapshotPlatform> snapshots({
    bool includeMetadataChanges = false,
    firestore_platform.ServerTimestampBehavior serverTimestampBehavior =
        firestore_platform.ServerTimestampBehavior.none,
    required firestore_platform.ListenSource listenSource,
  }) {
    final platform = firestore as _TestFirestorePlatform;
    if (collectionPath == 'properties') {
      platform.propertiesMetadataChangesRequests.add(includeMetadataChanges);
    }
    if (platform.blockedCollections.contains(collectionPath)) {
      final controller =
          StreamController<
            firestore_platform.QuerySnapshotPlatform
          >.broadcast();
      platform.blockedControllers.add(controller);
      return controller.stream;
    }
    final conditions = parameters['where'] as List<List<dynamic>>;
    final records = platform.recordsFor(collectionPath).where((record) {
      return conditions.every((condition) {
        final value = condition[2];
        return record.data.values.contains(value);
      });
    });
    final isFromCache =
        collectionPath == 'properties' && platform.propertiesFromCache;
    final documents = records
        .map(
          (record) => firestore_platform.DocumentSnapshotPlatform(
            firestore,
            '$collectionPath/${record.id}',
            record.data,
            firestore_platform.InternalSnapshotMetadata(
              hasPendingWrites: false,
              isFromCache: isFromCache,
            ),
          ),
        )
        .toList();

    final snapshot = firestore_platform.QuerySnapshotPlatform(
      documents,
      [],
      firestore_platform.SnapshotMetadataPlatform(false, isFromCache),
    );
    final controller =
        StreamController<firestore_platform.QuerySnapshotPlatform>.broadcast();
    scheduleMicrotask(() {
      controller.add(snapshot);
      controller.close();
    });
    return controller.stream;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestDocumentReference
    extends firestore_platform.DocumentReferencePlatform {
  final Map<String, dynamic>? recordData;

  _TestDocumentReference(super.firestore, super.path, this.recordData);

  @override
  Future<firestore_platform.DocumentSnapshotPlatform> get([
    firestore_platform.GetOptions options =
        const firestore_platform.GetOptions(),
  ]) async {
    return firestore_platform.DocumentSnapshotPlatform(
      firestore,
      path,
      recordData,
      firestore_platform.InternalSnapshotMetadata(
        hasPendingWrites: false,
        isFromCache: false,
      ),
    );
  }

  @override
  Future<void> set(
    Map<String, dynamic> data, [
    firestore_platform.SetOptions? options,
  ]) async {
    final pathParts = path.split('/');
    if (pathParts.first == 'units') {
      (firestore as _TestFirestorePlatform).units.add(
        _LeaseRecord(pathParts.last, Map<String, dynamic>.from(data)),
      );
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestAuthPlatform extends auth_platform.FirebaseAuthPlatform {
  auth_platform.UserPlatform? _user;

  _TestAuthPlatform(FirebaseApp app) : super(appInstance: app) {
    _user = _TestUserPlatform(
      this,
      auth_platform.InternalUserDetails(
        userInfo: auth_platform.InternalUserInfo(
          uid: 'landlord-1',
          isAnonymous: false,
          isEmailVerified: true,
        ),
        providerData: [],
      ),
    );
  }

  @override
  auth_platform.FirebaseAuthPlatform delegateFor({required FirebaseApp app}) =>
      this;

  @override
  auth_platform.FirebaseAuthPlatform setInitialValues({
    auth_platform.InternalUserDetails? currentUser,
    String? languageCode,
  }) => this;

  @override
  auth_platform.UserPlatform? get currentUser => _user;

  @override
  set currentUser(auth_platform.UserPlatform? value) => _user = value;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestUserPlatform extends auth_platform.UserPlatform {
  _TestUserPlatform(
    auth_platform.FirebaseAuthPlatform auth,
    auth_platform.InternalUserDetails user,
  ) : super(auth, _TestMultiFactorPlatform(auth), user);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestMultiFactorPlatform extends auth_platform.MultiFactorPlatform {
  _TestMultiFactorPlatform(super.auth);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FirebaseApp app;
  late _TestFirestorePlatform firestore;

  setUpAll(() async {
    firebase_core_test.setupFirebaseCoreMocks();
    app = await Firebase.initializeApp();
    auth_platform.FirebaseAuthPlatform.instance = _TestAuthPlatform(app);
    firestore = _TestFirestorePlatform(
      app,
      leases: [],
      units: [],
      charges: [],
      properties: [],
      payments: [],
    );
    firestore_platform.FirebaseFirestorePlatform.instance = firestore;
  });

  setUp(() {
    firestore.blockedCollections.clear();
    firestore.propertiesFromCache = false;
    firestore.propertiesMetadataChangesRequests.clear();
    firestore.properties.clear();
    firestore.payments.clear();
    firestore.units
      ..clear()
      ..addAll([
        _LeaseRecord('unit-101', {
          'landlordId': 'landlord-1',
          'propertyId': 'property-1',
          'roomNumber': '101',
          'baseRent': 125000,
          'status': 'occupied',
          'currentLeaseId': 'active-lease',
        }),
        _LeaseRecord('unit-202', {
          'landlordId': 'landlord-1',
          'propertyId': 'property-1',
          'roomNumber': '202',
          'baseRent': 90000,
          'securityDepositRequiredPaise': 1600000,
          'status': 'vacant',
          'currentLeaseId': null,
        }),
        _LeaseRecord('unit-303', {
          'landlordId': 'landlord-1',
          'propertyId': 'property-1',
          'roomNumber': '303',
          'baseRent': 85000,
          'status': 'vacant',
          'currentLeaseId': null,
        }),
      ]);
    firestore.leases
      ..clear()
      ..addAll([
        _LeaseRecord('active-lease', {
          'landlordId': 'landlord-1',
          'propertyId': 'property-1',
          'unitId': 'unit-101',
          'tenantName': 'Current Tenant',
          'tenantPhone': '555-0101',
          'joiningDate': '2025-10-01',
          'currentBaseRent': 125000,
          'status': 'active',
        }),
        _LeaseRecord('ended-lease-one', {
          'landlordId': 'landlord-1',
          'unitId': 'unit-101',
          'tenantName': 'Previous Tenant One',
          'joiningDate': '2024-01-01',
          'endDate': '2025-09-30',
          'status': 'ended',
        }),
        _LeaseRecord('ended-lease-two', {
          'landlordId': 'landlord-1',
          'unitId': 'unit-101',
          'tenantName': 'Previous Tenant Two',
          'joiningDate': '2023-01-01',
          'endDate': '2023-12-31',
          'status': 'ended',
        }),
        _LeaseRecord('other-room-lease', {
          'landlordId': 'landlord-1',
          'unitId': 'unit-202',
          'tenantName': 'Other Room Tenant',
          'joiningDate': '2025-02-01',
          'endDate': '2025-08-31',
          'status': 'ended',
        }),
      ]);
    final now = DateTime.now();
    firestore.charges
      ..clear()
      ..add(
        _LeaseRecord('active-charge', {
          'landlordId': 'landlord-1',
          'leaseId': 'active-lease',
          'billingMonth': '${now.year}-${now.month.toString().padLeft(2, '0')}',
          'status': 'paid',
          'lineItems': <dynamic>[],
          'subtotal': 125000,
          'total': 125000,
          'dueDate': '2025-10-05',
        }),
      );
  });

  testWidgets(
    'room history shows active and previous tenancies only for that room',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: PropertyDetailsScreen(
            propertyId: 'property-1',
            propertyData: {
              'name': 'Green Heights',
              'address': '1 Main Street',
              'joinCode': 'ABC12345',
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Unit 101'),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Unit 101'));
      await tester.pumpAndSettle();
      expect(find.text('Current Tenant'), findsOneWidget);
      expect(find.text('Joining Date:'), findsOneWidget);
      expect(find.text('2025-10-01'), findsOneWidget);
      expect(find.text('₹1250'), findsOneWidget);

      await tester.tap(find.text('Room History'));
      await tester.pumpAndSettle();
      expect(find.text('Current Tenant'), findsOneWidget);
      expect(find.text('2025-10-01 → Present'), findsOneWidget);
      expect(find.text('Active'), findsOneWidget);
      expect(find.text('Previous Tenant One'), findsOneWidget);
      expect(find.text('2024-01-01 → 2025-09-30'), findsOneWidget);
      expect(find.text('Ended'), findsNWidgets(2));
      expect(find.text('Previous Tenant Two'), findsOneWidget);
      expect(find.text('2023-01-01 → 2023-12-31'), findsOneWidget);
      expect(find.text('Other Room Tenant'), findsNothing);

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unit 202'));
      await tester.pumpAndSettle();

      expect(find.text('Other Room Tenant'), findsOneWidget);
      expect(find.text('Previous Tenant One'), findsNothing);
      expect(find.text('Previous Tenant Two'), findsNothing);
    },
  );

  testWidgets('room history shows the empty state when no leases exist', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: PropertyDetailsScreen(
          propertyId: 'property-1',
          propertyData: {
            'name': 'Green Heights',
            'address': '1 Main Street',
            'joinCode': 'ABC12345',
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Unit 303'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Unit 303'));
    await tester.pumpAndSettle();
    expect(
      find.text('No historical tenancies recorded for this room.'),
      findsOneWidget,
    );
  });

  testWidgets(
    'shows live unit and rent data, filters vacancy, and opens tenant assignment',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var assignmentOpened = false;
      await tester.pumpWidget(
        MaterialApp(
          home: PropertyDetailsScreen(
            propertyId: 'property-1',
            propertyData: const {
              'name': 'Green Heights',
              'address': '1 Main Street',
              'joinCode': 'ABC12345',
            },
            onAssignTenant: () => assignmentOpened = true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Total Units'), findsOneWidget);
      expect(find.text('1 / 3'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Unit 101'),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Paid'), findsOneWidget);

      final vacantFilter = find.byKey(const Key('property-unit-filter-Vacant'));
      await tester.ensureVisible(vacantFilter);
      await tester.pumpAndSettle();
      await tester.tap(vacantFilter);
      await tester.pumpAndSettle();
      expect(find.text('Unit 101'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('Unit 202'),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Unit 202'), findsOneWidget);
      expect(find.text('Deposit ₹16,000'), findsOneWidget);

      await tester.tap(find.byKey(const Key('assign-tenant-202')));
      expect(assignmentOpened, isTrue);
    },
  );

  testWidgets('add-unit form uses the current design and requires a deposit', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(
        home: PropertyDetailsScreen(
          propertyId: 'property-1',
          propertyData: {
            'name': 'Green Heights',
            'address': '1 Main Street',
            'joinCode': 'ABC12345',
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    final addUnitButton = find.byKey(const Key('property-details-add-unit'));
    await tester.scrollUntilVisible(
      addUnitButton,
      350,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(addUnitButton);
    await tester.pumpAndSettle();

    expect(find.text('Add a unit'), findsOneWidget);
    expect(find.text('Set rent and deposit for this unit'), findsOneWidget);
    expect(find.byType(TextFormField), findsNWidgets(3));
    expect(
      find.text(
        'This amount is used when a tenant is assigned. '
        'Enter 0 if no deposit is required.',
      ),
      findsOneWidget,
    );

    await tester.ensureVisible(
      find.byKey(const Key('property-add-unit-submit')),
    );
    await tester.tap(find.byKey(const Key('property-add-unit-submit')));
    await tester.pumpAndSettle();

    expect(find.text('Enter a unit number'), findsOneWidget);
    expect(find.text('Enter a valid monthly rent'), findsOneWidget);
    expect(
      find.text('Enter a valid amount with up to 2 decimal places'),
      findsOneWidget,
    );

    final fields = find.byType(TextFormField);
    await tester.ensureVisible(fields.at(0));
    await tester.enterText(fields.at(0), '404');
    await tester.ensureVisible(fields.at(1));
    await tester.enterText(fields.at(1), '12000');
    await tester.ensureVisible(fields.at(2));
    await tester.enterText(fields.at(2), '24000.00');
    await tester.ensureVisible(
      find.byKey(const Key('property-add-unit-submit')),
    );
    await tester.tap(find.byKey(const Key('property-add-unit-submit')));
    await tester.pumpAndSettle();

    expect(
      firestore.units.any((unit) => unit.data['roomNumber'] == '404'),
      isTrue,
    );
    expect(find.text('Unit added successfully.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('renders the property while active tenancy data is loading', (
    tester,
  ) async {
    firestore.blockedCollections.add('leases');
    await tester.pumpWidget(
      const MaterialApp(
        home: PropertyDetailsScreen(
          propertyId: 'property-1',
          propertyData: {
            'name': 'Green Heights',
            'address': '1 Main Street',
            'joinCode': 'ABC12345',
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Total Units'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Unit 101'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Unit 101'), findsOneWidget);

    await firestore.releaseBlockedCollections();
  });

  testWidgets('shows properties while current lease totals are loading', (
    tester,
  ) async {
    firestore.properties.add(
      const _LeaseRecord('property-1', {
        'landlordId': 'landlord-1',
        'name': 'Green Heights',
        'propertyType': 'Apartment',
        'address': '1 Main Street',
        'joinCode': 'ABC12345',
      }),
    );
    firestore.blockedCollections.add('leases');

    await tester.pumpWidget(
      const MaterialApp(
        home: LandlordDashboardScreen(landlordId: 'landlord-1'),
      ),
    );
    await tester.pump();
    expect(find.text('Portfolio · 1 properties'), findsOneWidget);
    await tester.tap(find.text('Properties').last);
    await tester.pumpAndSettle();

    expect(find.text('Green Heights'), findsOneWidget);
    expect(find.text('TOTAL UNITS'), findsOneWidget);
    expect(find.text('Loading properties...'), findsNothing);

    await firestore.releaseBlockedCollections();
  });

  testWidgets('does not show an empty state for an empty cache snapshot', (
    tester,
  ) async {
    firestore.propertiesFromCache = true;

    await tester.pumpWidget(
      const MaterialApp(
        home: LandlordDashboardScreen(landlordId: 'landlord-1'),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Properties').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Checking for properties...'), findsOneWidget);
    expect(find.text('No properties have been added yet.'), findsNothing);
    expect(firestore.propertiesMetadataChangesRequests, contains(true));
  });
}
