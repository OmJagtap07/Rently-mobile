import 'package:app/dashboards/landlord/landlord_payment_review_screen.dart';
import 'package:app/services/landlord_payment_review_repository.dart';
import 'package:app/services/security_deposit_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('merges rent and deposit proofs into the review queue', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final rentRepository = _PaymentReviewRepository([_rentReview()]);
    final depositRepository = _DepositReviewRepository([_depositAttempt()]);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LandlordPaymentReviewScreen(
            repository: rentRepository,
            securityDepositRepository: depositRepository,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Rent Dec 2026'), findsOneWidget);
    expect(find.text('Amount due: ₹1,000'), findsOneWidget);
    expect(find.text('Amount claimed: ₹1,000'), findsOneWidget);
    expect(find.text('Attempt 2'), findsOneWidget);
    expect(
      find.text('Submitted after the rent due date (2026-12-10).'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('payment-review-list-toggle')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const Key('payment-review-list-item-rent:rent-payment-1')),
      findsOneWidget,
    );
    expect(
      find.byKey(
        const Key('payment-review-list-item-deposit:deposit-attempt-1'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('payment-review-property-filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lake View').last);
    await tester.pumpAndSettle();
    expect(
      find.byKey(
        const Key('payment-review-list-item-deposit:deposit-attempt-1'),
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('payment-review-list-item-rent:rent-payment-1')),
      findsNothing,
    );
  });

  testWidgets('confirms a review and allows a safe undo from the snackbar', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final rentRepository = _PaymentReviewRepository([_rentReview()]);
    final depositRepository = _DepositReviewRepository([]);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LandlordPaymentReviewScreen(
            repository: rentRepository,
            securityDepositRepository: depositRepository,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final utr = find.byKey(const Key('payment-review-utr-rent:rent-payment-1'));
    await tester.dragUntilVisible(
      utr,
      find.byType(ListView),
      const Offset(0, -400),
    );
    await tester.pumpAndSettle();
    await tester.enterText(utr, '123450987654');
    final confirm = find.byKey(const Key('accept-payment-rent:rent-payment-1'));
    await tester.dragUntilVisible(
      confirm,
      find.byType(ListView),
      const Offset(0, -400),
    );
    await tester.pumpAndSettle();
    await tester.tap(confirm);
    await tester.pumpAndSettle();

    expect(rentRepository.decisions.single.decision, 'accept');
    expect(rentRepository.decisions.single.transactionRef, '123450987654');
    expect(find.text('Payment confirmed received.'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();

    expect(rentRepository.undoCount, 1);
    expect(
      find.byKey(const Key('payment-review-card-rent:rent-payment-1')),
      findsOneWidget,
    );
  });

  testWidgets('confirms and undoes a deposit review through its repository', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final depositRepository = _DepositReviewRepository([_depositAttempt()]);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LandlordPaymentReviewScreen(
            repository: _PaymentReviewRepository([]),
            securityDepositRepository: depositRepository,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final confirm = find.byKey(
      const Key('accept-payment-deposit:deposit-attempt-1'),
    );
    await tester.dragUntilVisible(
      confirm,
      find.byType(ListView),
      const Offset(0, -400),
    );
    await tester.pumpAndSettle();
    await tester.tap(confirm);
    await tester.pumpAndSettle();

    expect(depositRepository.decisions.single, 'accept');
    expect(find.text('Payment confirmed received.'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();

    expect(depositRepository.undoCount, 1);
    expect(
      find.byKey(const Key('payment-review-card-deposit:deposit-attempt-1')),
      findsOneWidget,
    );
  });
}

class _PaymentReviewRepository implements LandlordPaymentReviewRepository {
  _PaymentReviewRepository(this.payments);

  final List<LandlordPaymentReview> payments;
  final List<VerifyUpiPaymentRequest> decisions = [];
  int undoCount = 0;

  @override
  Stream<List<LandlordPaymentReview>> watchPendingPayments() =>
      Stream.value(payments);

  @override
  Future<DateTime?> fetchLastReviewedAt() async => null;

  @override
  Future<VerifyUpiPaymentResult> decidePayment(
    VerifyUpiPaymentRequest request,
  ) async {
    decisions.add(request);
    return VerifyUpiPaymentResult(
      paymentId: request.paymentId,
      decision: request.decision,
      rentChargeStatus: request.decision == 'accept' ? 'paid' : 'due',
      reviewActionId: 'review-action-1',
    );
  }

  @override
  Future<void> undoDecision({
    required String paymentId,
    required String reviewActionId,
  }) async {
    undoCount++;
  }
}

class _DepositReviewRepository extends Fake
    implements SecurityDepositRepository {
  _DepositReviewRepository(this.attempts);

  final List<SecurityDepositAttempt> attempts;
  final List<String> decisions = [];
  int undoCount = 0;

  @override
  Stream<List<SecurityDepositAttempt>> watchPendingLandlordAttempts() =>
      Stream.value(attempts);

  @override
  Future<DateTime?> fetchLastReviewedAt() async => null;

  @override
  Future<SecurityDepositReviewResult> review({
    required String attemptId,
    required String decision,
    String? rejectionReason,
    String? transactionRef,
  }) async {
    decisions.add(decision);
    return SecurityDepositReviewResult(
      attemptId: attemptId,
      decision: decision,
      depositStatus: 'partially_received',
      reviewActionId: 'deposit-review-action-1',
    );
  }

  @override
  Future<void> undoReview({
    required String attemptId,
    required String reviewActionId,
  }) async {
    undoCount++;
  }
}

LandlordPaymentReview _rentReview() => LandlordPaymentReview(
  paymentId: 'rent-payment-1',
  rentChargeId: 'rent-charge-1',
  leaseId: 'lease-1',
  tenantId: 'tenant-1',
  landlordId: 'landlord-1',
  propertyId: 'property-1',
  unitId: 'unit-1',
  tenantName: 'Tenant Rent',
  propertyName: 'Jagtap Heights',
  roomNumber: '12',
  billingMonth: '2026-12',
  amountPaise: 100000,
  amountDuePaise: 100000,
  amountClaimedPaise: 100000,
  attemptNumber: 2,
  dueDate: '2026-12-10',
  transactionRef: '123456789012',
  submittedAt: DateTime.utc(2026, 12, 11),
  proofUrl: 'https://res.cloudinary.com/example/image/upload/proof.jpg',
  leaseStatus: 'active',
  paymentDate: '2026-12-11',
);

SecurityDepositAttempt _depositAttempt() => SecurityDepositAttempt(
  id: 'deposit-attempt-1',
  leaseId: 'lease-2',
  tenantId: 'tenant-2',
  landlordId: 'landlord-1',
  propertyId: 'property-2',
  unitId: 'unit-2',
  amountPaise: 50000,
  amountDuePaise: 125000,
  attemptNumber: 1,
  transactionRef: '987654321012',
  status: 'pending_verification',
  submittedAt: DateTime.utc(2026, 12, 12),
  paymentDate: '2026-12-12',
  proofUrl: 'https://res.cloudinary.com/example/image/upload/deposit.jpg',
  tenantName: 'Tenant Deposit',
  propertyName: 'Lake View',
  roomNumber: '4',
);
