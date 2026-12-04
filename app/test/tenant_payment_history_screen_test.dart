import 'dart:async';

import 'package:app/dashboards/tenant/tenant_payment_history_screen.dart';
import 'package:app/services/tenant_payment_history_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

TenantPaymentHistoryEntry entry({
  required String id,
  required String billingMonth,
  required String status,
  required DateTime submittedAt,
  DateTime? reviewedAt,
  String? rejectionReason,
  String? rejectionExplanation,
  String? proofUrl,
}) => TenantPaymentHistoryEntry(
  paymentId: id,
  rentChargeId: 'lease_$billingMonth',
  billingMonth: billingMonth,
  amountPaise: 12345,
  status: status,
  submittedAt: submittedAt,
  reviewedAt: reviewedAt,
  transactionRef: 'UTR$id',
  rejectionReason: rejectionReason,
  rejectionExplanation: rejectionExplanation,
  proofUrl: proofUrl,
);

class FakeTenantPaymentHistoryRepository
    implements TenantPaymentHistoryRepository {
  FakeTenantPaymentHistoryRepository(this.streams);

  final List<Stream<List<TenantPaymentHistoryEntry>>> streams;
  int watchCount = 0;

  @override
  Stream<List<TenantPaymentHistoryEntry>> watchTenantPayments() {
    watchCount++;
    if (streams.isEmpty) return Stream.value(const []);
    return streams.removeAt(0);
  }
}

Future<void> pumpHistory(
  WidgetTester tester,
  TenantPaymentHistoryRepository repository,
) async {
  await tester.pumpWidget(
    MaterialApp(home: TenantPaymentHistoryScreen(repository: repository)),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('lists attempts in newest-submission-first order', (
    tester,
  ) async {
    final repository = FakeTenantPaymentHistoryRepository([
      Stream.value([
        entry(
          id: 'newer',
          billingMonth: '2026-04',
          status: 'verified',
          submittedAt: DateTime.utc(2026, 4, 5),
        ),
        entry(
          id: 'older',
          billingMonth: '2026-03',
          status: 'rejected',
          submittedAt: DateTime.utc(2026, 3, 5),
        ),
      ]),
    ]);

    await pumpHistory(tester, repository);

    expect(
      tester.getTopLeft(find.byKey(const Key('tenant-payment-newer'))).dy,
      lessThan(
        tester.getTopLeft(find.byKey(const Key('tenant-payment-older'))).dy,
      ),
    );
    expect(find.text('April 2026'), findsOneWidget);
    expect(find.text('Amount: ₹123.45'), findsNWidgets(2));
  });

  testWidgets('renders pending, verified, and rejected statuses', (
    tester,
  ) async {
    final repository = FakeTenantPaymentHistoryRepository([
      Stream.value([
        entry(
          id: 'pending',
          billingMonth: '2026-03',
          status: 'pending_verification',
          submittedAt: DateTime.utc(2026, 3, 5),
        ),
        entry(
          id: 'verified',
          billingMonth: '2026-02',
          status: 'verified',
          submittedAt: DateTime.utc(2026, 2, 5),
        ),
        entry(
          id: 'rejected',
          billingMonth: '2026-01',
          status: 'rejected',
          submittedAt: DateTime.utc(2026, 1, 5),
        ),
      ]),
    ]);

    await pumpHistory(tester, repository);

    expect(find.text('Pending verification'), findsOneWidget);
    expect(find.text('Verified'), findsOneWidget);
    expect(find.text('Rejected'), findsOneWidget);
  });

  testWidgets('details distinguish submission and landlord decision dates', (
    tester,
  ) async {
    final repository = FakeTenantPaymentHistoryRepository([
      Stream.value([
        entry(
          id: 'reviewed',
          billingMonth: '2026-03',
          status: 'verified',
          submittedAt: DateTime.utc(2026, 3, 5, 12),
          reviewedAt: DateTime.utc(2026, 4, 6, 9),
        ),
        entry(
          id: 'pending',
          billingMonth: '2026-02',
          status: 'pending_verification',
          submittedAt: DateTime.utc(2026, 2, 5, 12),
        ),
      ]),
    ]);

    await pumpHistory(tester, repository);
    await tester.tap(find.byKey(const Key('tenant-payment-reviewed')));
    await tester.pumpAndSettle();

    final reviewedDetails = find.byKey(
      const Key('tenant-payment-details-reviewed'),
    );
    expect(
      find.descendant(
        of: reviewedDetails,
        matching: find.text('Submitted: 2026-03-05 12:00 UTC'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: reviewedDetails,
        matching: find.text('Landlord decision: 2026-04-06 09:00 UTC'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tenant-payment-pending')));
    await tester.pumpAndSettle();
    final pendingDetails = find.byKey(
      const Key('tenant-payment-details-pending'),
    );
    expect(
      find.descendant(
        of: pendingDetails,
        matching: find.text('Submitted: 2026-02-05 12:00 UTC'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: pendingDetails,
        matching: find.textContaining('Landlord decision:'),
      ),
      findsNothing,
    );
  });

  testWidgets('shows rejection reason and explanation in payment details', (
    tester,
  ) async {
    final repository = FakeTenantPaymentHistoryRepository([
      Stream.value([
        entry(
          id: 'rejected',
          billingMonth: '2026-03',
          status: 'rejected',
          submittedAt: DateTime.utc(2026, 3, 5),
          reviewedAt: DateTime.utc(2026, 3, 6),
          rejectionReason: 'Other',
          rejectionExplanation: 'The screenshot is not readable.',
        ),
      ]),
    ]);

    await pumpHistory(tester, repository);
    await tester.tap(find.byKey(const Key('tenant-payment-rejected')));
    await tester.pumpAndSettle();

    expect(find.text('Rejection reason: Other'), findsOneWidget);
    expect(
      find.text('Explanation: The screenshot is not readable.'),
      findsOneWidget,
    );
    expect(find.text('UTR/reference: UTRrejected'), findsOneWidget);
  });

  testWidgets('displays and opens proof screenshot when available', (
    tester,
  ) async {
    final repository = FakeTenantPaymentHistoryRepository([
      Stream.value([
        entry(
          id: 'with-proof',
          billingMonth: '2026-03',
          status: 'verified',
          submittedAt: DateTime.utc(2026, 3, 5),
          proofUrl: 'https://res.cloudinary.com/demo/image/upload/proof.jpg',
        ),
      ]),
    ]);

    await pumpHistory(tester, repository);
    await tester.tap(find.byKey(const Key('tenant-payment-with-proof')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const Key('tenant-payment-proof-image-with-proof')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('tenant-payment-proof-with-proof')));
    await tester.pump();
    expect(
      find.byKey(const Key('tenant-payment-proof-full-with-proof')),
      findsOneWidget,
    );
  });

  testWidgets('shows loading, empty, and retryable error states', (
    tester,
  ) async {
    final loadingController =
        StreamController<List<TenantPaymentHistoryEntry>>();
    final loadingRepository = FakeTenantPaymentHistoryRepository([
      loadingController.stream,
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: TenantPaymentHistoryScreen(repository: loadingRepository),
      ),
    );
    await tester.pump();
    expect(
      find.byKey(const Key('tenant-payment-history-loading')),
      findsOneWidget,
    );
    await loadingController.close();

    final emptyRepository = FakeTenantPaymentHistoryRepository([
      Stream.value(const []),
    ]);
    await pumpHistory(tester, emptyRepository);
    expect(
      find.byKey(const Key('tenant-payment-history-empty')),
      findsOneWidget,
    );

    final errorRepository = FakeTenantPaymentHistoryRepository([
      Stream.error(StateError('permission denied')),
      Stream.value([
        entry(
          id: 'retry',
          billingMonth: '2026-03',
          status: 'verified',
          submittedAt: DateTime.utc(2026, 3, 5),
        ),
      ]),
    ]);
    await pumpHistory(tester, errorRepository);
    expect(
      find.textContaining('Could not load your payment history'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('retry-tenant-payment-history')));
    await tester.pumpAndSettle();
    expect(errorRepository.watchCount, 2);
    expect(find.byKey(const Key('tenant-payment-retry')), findsOneWidget);
  });
}
