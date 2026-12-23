import 'package:app/dashboards/landlord/landlord_tenants_screen.dart';
import 'package:app/services/monthly_billing_repository.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const application = LandlordTenantApplication(
    id: 'application-1',
    tenantName: 'Ananya Verma',
    tenantPhone: '9876543210',
    propertyId: 'property-1',
    propertyName: 'Emerald Heights',
    peopleStaying: '2',
    expectedMoveInDate: '2027-01-01',
    occupation: 'working_professional',
    organizationName: 'Acme Studio',
  );
  const lease = BillingLease(
    id: 'lease-1',
    tenantId: 'tenant-1',
    landlordId: 'landlord-1',
    propertyId: 'property-1',
    unitId: 'unit-402',
    tenantName: 'Kabir Sharma',
    propertyName: 'Emerald Heights',
    roomNumber: '402',
    currentBaseRent: 2000000,
    joiningDate: '2026-01-15',
    rentDueDay: 15,
  );

  test('derives legacy due days and clamps short-month billing dates', () {
    expect(rentDueDayFromLeaseData({'joiningDate': '2026-01-31'}), 31);
    expect(rentDueDayFromLeaseData({'joiningDate': '2026-02-29'}), isNull);
    expect(rentDueDateForBillingMonth('2026-02', 31), '2026-02-28');
    expect(rentDueDateForBillingMonth('2024-02', 31), '2024-02-29');
    expect(formatRentDueDay(11), '11th');
    expect(formatRentDueDay(21), '21st');
  });

  testWidgets('renders live application details and invokes review actions', (
    tester,
  ) async {
    _useMobileViewport(tester);
    LandlordTenantApplication? reviewedApplication;
    LandlordTenantApplication? declinedApplication;

    await tester.pumpWidget(
      _app(
        applications: const [application],
        leases: const [lease],
        onReview: (value) => reviewedApplication = value,
        onDecline: (value) => declinedApplication = value,
      ),
    );

    expect(find.text('Tenants'), findsOneWidget);
    expect(find.text('Applications (1)'), findsOneWidget);
    expect(find.text('Active (1)'), findsOneWidget);
    expect(find.text('Total Portfolio'), findsOneWidget);
    expect(find.text('Ananya Verma'), findsOneWidget);
    expect(find.text('Emerald Heights'), findsOneWidget);
    expect(
      find.textContaining('2 people · Working professional'),
      findsOneWidget,
    );
    expect(find.text('Confirmed after review'), findsOneWidget);
    expect(find.text('₹20,000/mo'), findsNothing);

    await tester.tap(find.text('Review Application'));
    await tester.pump();
    expect(reviewedApplication, application);

    await tester.tap(find.text('Decline'));
    await tester.pump();
    expect(declinedApplication, application);
  });

  testWidgets('filters and searches active leases using live rent and unit', (
    tester,
  ) async {
    _useMobileViewport(tester);
    BillingLease? managedLease;

    await tester.pumpWidget(
      _app(
        applications: const [application],
        leases: const [lease],
        onManageProperty: (value) => managedLease = value,
      ),
    );

    await tester.ensureVisible(find.text('Active (1)'));
    await tester.tap(find.text('Active (1)'));
    await tester.pumpAndSettle();

    expect(find.text('Kabir Sharma'), findsOneWidget);
    expect(find.text('Ananya Verma'), findsNothing);
    expect(find.textContaining('Unit 402'), findsOneWidget);
    expect(find.text('₹20,000/mo'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'unit 402');
    await tester.pumpAndSettle();
    expect(find.text('Kabir Sharma'), findsOneWidget);

    await tester.tap(find.text('Manage Property'));
    await tester.pump();
    expect(managedLease, lease);
  });

  testWidgets('saves an individually configured tenant rent due day', (
    tester,
  ) async {
    _useMobileViewport(tester);
    int? updatedDay;

    await tester.pumpWidget(
      _app(
        applications: const [],
        leases: const [lease],
        onUpdateRentDueDay: (_, day) async {
          updatedDay = day;
        },
      ),
    );
    await tester.ensureVisible(find.text('Active (1)'));
    await tester.tap(find.text('Active (1)'));
    await tester.pumpAndSettle();
    expect(
      find.text('Joined 15 Jan 2026 · Monthly due day: 15th'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('edit-tenant-rent-due-day')));
    await tester.pumpAndSettle();
    expect(find.text('Monthly rent due date'), findsOneWidget);

    await tester.tap(find.byKey(const Key('rent-due-day-selector')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('22nd').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(updatedDay, 22);
  });

  test('LandlordTenantApplication.fromDocument extracts expectedMoveInDate correctly', () {
    final doc = _FakeQueryDocumentSnapshot({
      'tenantName': 'Rohan Das',
      'propertyId': 'prop-99',
      'propertyName': 'Skyline Towers',
      'applicationDetails': {
        'expectedMoveInDate': '2027-12-01',
        'peopleStaying': '1',
      },
    }, id: 'app-99');

    final app = LandlordTenantApplication.fromDocument(doc);
    expect(app.expectedMoveInDate, '2027-12-01');
  });
}

class _FakeQueryDocumentSnapshot extends Fake
    implements QueryDocumentSnapshot<Map<String, dynamic>> {
  _FakeQueryDocumentSnapshot(this._data, {required this.id});

  final Map<String, dynamic> _data;
  @override
  final String id;

  @override
  Map<String, dynamic> data() => _data;
}

void _useMobileViewport(WidgetTester tester) {
  tester.view
    ..physicalSize = const Size(390, 844)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Widget _app({
  required List<LandlordTenantApplication> applications,
  required List<BillingLease> leases,
  ValueChanged<LandlordTenantApplication>? onReview,
  ValueChanged<LandlordTenantApplication>? onDecline,
  ValueChanged<BillingLease>? onManageProperty,
  Future<void> Function(BillingLease lease, int rentDueDay)? onUpdateRentDueDay,
}) {
  return MaterialApp(
    home: Scaffold(
      body: LandlordTenantsContent(
        pendingApplications: applications,
        activeLeases: leases,
        onReviewApplication: onReview ?? (_) {},
        onDeclineApplication: onDecline ?? (_) {},
        onManageProperty: onManageProperty ?? (_) {},
        onUpdateRentDueDay: onUpdateRentDueDay ?? (_, _) async {},
      ),
    ),
  );
}
