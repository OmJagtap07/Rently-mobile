import 'dart:async';

import 'package:app/dashboards/landlord/landlord_payment_history_screen.dart';
import 'package:app/services/landlord_payment_history_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

LandlordPaymentHistoryEntry entry({
  required String id,
  required String status,
  required DateTime submittedAt,
  String tenantName = 'Tenant One',
  String propertyId = 'property-1',
  String propertyName = 'Maple House',
  String unitLabel = 'Room 2',
  String? billingMonth = '2026-11',
  DateTime? reviewedAt,
  String? rejectionReason,
  String? rejectionExplanation,
  String? proofUrl,
  String? leaseStatus,
}) => LandlordPaymentHistoryEntry(
  paymentId: id,
  landlordId: 'landlord-1',
  status: status,
  amountPaise: 125000,
  submittedAt: submittedAt,
  tenantId: 'tenant-1',
  propertyId: propertyId,
  billingMonth: billingMonth,
  reviewedAt: reviewedAt,
  transactionRef: 'UTR-$id',
  rejectionReason: rejectionReason,
  rejectionExplanation: rejectionExplanation,
  proofUrl: proofUrl,
  leaseStatus: leaseStatus,
  tenantName: tenantName,
  propertyName: propertyName,
  unitLabel: unitLabel,
);

class FakeLandlordPaymentHistoryRepository
    implements LandlordPaymentHistoryRepository {
  FakeLandlordPaymentHistoryRepository(this.streams);

  final List<Stream<List<LandlordPaymentHistoryEntry>>> streams;
  int watchCount = 0;

  @override
  Stream<List<LandlordPaymentHistoryEntry>> watchPayments() {
    watchCount++;
    if (streams.isEmpty) return Stream.value(const []);
    return streams.removeAt(0);
  }
}

Future<void> pumpHistory(
  WidgetTester tester,
  LandlordPaymentHistoryRepository repository,
) async {
  await tester.pumpWidget(
    MaterialApp(home: LandlordPaymentHistoryScreen(repository: repository)),
  );
  await tester.pumpAndSettle();
}

Future<void> selectFilter(
  WidgetTester tester,
  Key dropdownKey,
  String itemLabel,
) async {
  await tester.tap(find.byKey(dropdownKey));
  await tester.pumpAndSettle();
  await tester.tap(find.text(itemLabel).last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows all statuses and sorts newest submission first', (
    tester,
  ) async {
    final repository = FakeLandlordPaymentHistoryRepository([
      Stream.value([
        entry(
          id: 'rejected',
          status: 'rejected',
          submittedAt: DateTime.utc(2026, 9, 1),
          rejectionReason: 'Incorrect UTR/reference number',
        ),
        entry(
          id: 'pending',
          status: 'pending_verification',
          submittedAt: DateTime.utc(2026, 11, 1),
        ),
        entry(
          id: 'verified',
          status: 'verified',
          submittedAt: DateTime.utc(2026, 10, 1),
        ),
      ]),
    ]);

    await pumpHistory(tester, repository);

    expect(
      tester
          .getTopLeft(find.byKey(const Key('landlord-payment-history-pending')))
          .dy,
      lessThan(
        tester
            .getTopLeft(
              find.byKey(const Key('landlord-payment-history-verified')),
            )
            .dy,
      ),
    );
    expect(find.text('Pending verification'), findsOneWidget);
    expect(find.text('Verified'), findsOneWidget);
    expect(find.text('Rejected'), findsOneWidget);
  });

  testWidgets('filters the authorized records by status, property, and month', (
    tester,
  ) async {
    final repository = FakeLandlordPaymentHistoryRepository([
      Stream.value([
        entry(
          id: 'verified-march',
          status: 'verified',
          submittedAt: DateTime.utc(2026, 3, 5),
          propertyId: 'property-1',
          propertyName: 'Maple House',
          billingMonth: '2026-03',
        ),
        entry(
          id: 'rejected-march',
          status: 'rejected',
          submittedAt: DateTime.utc(2026, 3, 4),
          propertyId: 'property-1',
          propertyName: 'Maple House',
          billingMonth: '2026-03',
        ),
        entry(
          id: 'pending-april',
          status: 'pending_verification',
          submittedAt: DateTime.utc(2026, 4, 2),
          propertyId: 'property-2',
          propertyName: 'Pine Court',
          billingMonth: '2026-04',
        ),
      ]),
    ]);

    await pumpHistory(tester, repository);

    await selectFilter(
      tester,
      const Key('landlord-payment-status-filter'),
      'Verified',
    );
    expect(
      find.byKey(const Key('landlord-payment-history-verified-march')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('landlord-payment-history-rejected-march')),
      findsNothing,
    );
    expect(
      find.byKey(const Key('landlord-payment-history-pending-april')),
      findsNothing,
    );

    await selectFilter(
      tester,
      const Key('landlord-payment-status-filter'),
      'All statuses',
    );
    await selectFilter(
      tester,
      const Key('landlord-payment-property-filter'),
      'Pine Court',
    );
    expect(
      find.byKey(const Key('landlord-payment-history-pending-april')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('landlord-payment-history-verified-march')),
      findsNothing,
    );

    await selectFilter(
      tester,
      const Key('landlord-payment-property-filter'),
      'All properties',
    );
    await selectFilter(
      tester,
      const Key('landlord-payment-month-filter'),
      'March 2026',
    );
    expect(
      find.byKey(const Key('landlord-payment-history-verified-march')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('landlord-payment-history-rejected-march')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('landlord-payment-history-pending-april')),
      findsNothing,
    );
  });

  testWidgets('shows tenant, property, unit and date details distinctly', (
    tester,
  ) async {
    final repository = FakeLandlordPaymentHistoryRepository([
      Stream.value([
        entry(
          id: 'historical',
          status: 'verified',
          submittedAt: DateTime.utc(2026, 10, 31, 23, 55),
          reviewedAt: DateTime.utc(2026, 11, 1, 0, 5),
          leaseStatus: 'ended',
        ),
      ]),
    ]);

    await pumpHistory(tester, repository);

    expect(find.text('Tenant One'), findsOneWidget);
    expect(find.text('Maple House • Room 2'), findsOneWidget);
    expect(find.text('Billing month: November 2026'), findsOneWidget);
    expect(find.text('Amount: ₹1,250'), findsOneWidget);
    expect(find.text('Submitted: 2026-10-31 23:55 UTC'), findsOneWidget);
    expect(
      find.text('Landlord decision: 2026-11-01 00:05 UTC'),
      findsOneWidget,
    );
    expect(find.text('Historical lease'), findsOneWidget);

    await tester.tap(
      find.byKey(const Key('landlord-payment-history-historical')),
    );
    await tester.pumpAndSettle();
    expect(find.text('UTR/reference: UTR-historical'), findsOneWidget);
  });

  testWidgets('displays rejection details and opens available proof', (
    tester,
  ) async {
    final repository = FakeLandlordPaymentHistoryRepository([
      Stream.value([
        entry(
          id: 'rejected',
          status: 'rejected',
          submittedAt: DateTime.utc(2026, 11, 1),
          reviewedAt: DateTime.utc(2026, 11, 2),
          rejectionReason: 'Other',
          rejectionExplanation: 'The screenshot does not match the bill.',
          proofUrl:
              'https://res.cloudinary.com/demo/image/upload/payment-proof.jpg',
        ),
      ]),
    ]);

    await pumpHistory(tester, repository);
    await tester.tap(
      find.byKey(const Key('landlord-payment-history-rejected')),
    );
    await tester.pumpAndSettle();

    expect(find.text('Rejection reason: Other'), findsOneWidget);
    expect(
      find.text('Explanation: The screenshot does not match the bill.'),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('landlord-payment-proof-image-rejected')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('landlord-payment-proof-rejected')));
    await tester.pump();
    expect(
      find.byKey(const Key('landlord-payment-proof-full-rejected')),
      findsOneWidget,
    );
  });

  testWidgets('uses safe fallbacks for missing historical details and proof', (
    tester,
  ) async {
    final repository = FakeLandlordPaymentHistoryRepository([
      Stream.value([
        entry(
          id: 'missing-links',
          status: 'pending_verification',
          submittedAt: DateTime.utc(2026, 11, 1),
          tenantName: 'Tenant details unavailable',
          propertyName: 'Property details unavailable',
          unitLabel: 'Unit details unavailable',
          billingMonth: null,
        ),
      ]),
    ]);

    await pumpHistory(tester, repository);
    await tester.tap(
      find.byKey(const Key('landlord-payment-history-missing-links')),
    );
    await tester.pumpAndSettle();

    expect(find.text('Billing month: Unavailable'), findsNWidgets(2));
    expect(find.text('Proof screenshot is unavailable.'), findsOneWidget);
    expect(find.text('Tenant details unavailable'), findsWidgets);
    expect(
      find.textContaining('Property details unavailable'),
      findsNWidgets(2),
    );
    expect(find.textContaining('Unit details unavailable'), findsNWidgets(2));
  });

  testWidgets('shows loading, empty, and retryable error states', (
    tester,
  ) async {
    final loadingController =
        StreamController<List<LandlordPaymentHistoryEntry>>();
    final loadingRepository = FakeLandlordPaymentHistoryRepository([
      loadingController.stream,
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: LandlordPaymentHistoryScreen(repository: loadingRepository),
      ),
    );
    await tester.pump();
    expect(
      find.byKey(const Key('landlord-payment-history-loading')),
      findsOneWidget,
    );
    await loadingController.close();

    final emptyRepository = FakeLandlordPaymentHistoryRepository([
      Stream.value(const []),
    ]);
    await pumpHistory(tester, emptyRepository);
    expect(find.text('No payment attempts yet.'), findsOneWidget);

    final errorRepository = FakeLandlordPaymentHistoryRepository([
      Stream.error(StateError('permission denied')),
      Stream.value([
        entry(
          id: 'retry',
          status: 'verified',
          submittedAt: DateTime.utc(2026, 11, 1),
        ),
      ]),
    ]);
    await pumpHistory(tester, errorRepository);
    expect(
      find.textContaining('Could not load payment history'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('retry-landlord-payment-history')));
    await tester.pumpAndSettle();
    expect(errorRepository.watchCount, 2);
    expect(
      find.byKey(const Key('landlord-payment-history-retry')),
      findsOneWidget,
    );
  });

  testWidgets('archive is read-only and has no decision actions', (
    tester,
  ) async {
    final repository = FakeLandlordPaymentHistoryRepository([
      Stream.value([
        entry(
          id: 'pending',
          status: 'pending_verification',
          submittedAt: DateTime.utc(2026, 11, 1),
        ),
      ]),
    ]);

    await pumpHistory(tester, repository);

    expect(find.text('Accept'), findsNothing);
    expect(find.text('Reject'), findsNothing);
    expect(find.byType(IconButton), findsNothing);
  });
}
