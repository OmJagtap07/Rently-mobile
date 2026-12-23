import 'package:app/dashboards/landlord/landlord_security_deposit_screen.dart';
import 'package:app/services/security_deposit_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('rejects a pending deposit proof with a reason', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repository = _SecurityDepositRepository();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LandlordSecurityDepositScreen(repository: repository),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final reject = find.byKey(const Key('reject-deposit-attempt-1'));
    await tester.dragUntilVisible(
      reject,
      find.byType(ListView),
      const Offset(0, -400),
    );
    await tester.pumpAndSettle();
    await tester.tap(reject);
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('deposit-rejection-reason')),
      'Payment details do not match.',
    );
    await tester.tap(find.byKey(const Key('confirm-deposit-rejection')));
    await tester.pumpAndSettle();

    expect(repository.reviewedDecision, 'reject');
    expect(repository.reviewedReason, 'Payment details do not match.');
    expect(
      find.text(
        'Deposit installment rejected. The tenant can submit a replacement.',
      ),
      findsOneWidget,
    );
  });
}

class _SecurityDepositRepository extends Fake
    implements SecurityDepositRepository {
  String? reviewedDecision;
  String? reviewedReason;

  @override
  Stream<List<SecurityDepositSummary>> watchLandlordDeposits() =>
      Stream.value(const []);

  @override
  Stream<List<SecurityDepositAttempt>> watchPendingLandlordAttempts() =>
      Stream.value([_pendingAttempt]);

  @override
  Future<SecurityDepositReviewResult> review({
    required String attemptId,
    required String decision,
    String? rejectionReason,
    String? transactionRef,
  }) async {
    reviewedDecision = decision;
    reviewedReason = rejectionReason;
    return SecurityDepositReviewResult(
      attemptId: attemptId,
      decision: decision,
      depositStatus: 'unpaid',
      reviewActionId: '',
    );
  }
}

final _pendingAttempt = SecurityDepositAttempt(
  id: 'attempt-1',
  leaseId: 'lease-1',
  tenantId: 'tenant-1',
  landlordId: 'landlord-1',
  propertyId: 'property-1',
  unitId: 'unit-1',
  amountPaise: 100000,
  transactionRef: 'UTR123456789',
  status: 'pending_verification',
  submittedAt: DateTime.utc(2026, 12, 16),
  paymentDate: '2026-12-16',
  proofUrl: 'https://example.com/proof.jpg',
  tenantName: 'Tenant',
  propertyName: 'Property',
  roomNumber: '1',
);
