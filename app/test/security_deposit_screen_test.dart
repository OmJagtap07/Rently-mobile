import 'dart:typed_data';

import 'package:app/dashboards/landlord/landlord_security_deposit_screen.dart';
import 'package:app/dashboards/tenant/tenant_security_deposit_screen.dart';
import 'package:app/services/security_deposit_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('tenant is prompted to sign in without exposing deposit data', (
    tester,
  ) async {
    final repository = _FakeSecurityDepositRepository()
      ..authChanges = Stream.value(null);

    await tester.pumpWidget(
      MaterialApp(
        home: TenantSecurityDepositScreen(
          leaseId: 'lease-1',
          repository: repository,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Sign in to view your security deposit.'), findsOneWidget);
    expect(
      find.byKey(const Key('tenant-security-deposit-summary')),
      findsNothing,
    );
  });

  testWidgets('tenant receives a real empty state when no deposit exists', (
    tester,
  ) async {
    final repository = _FakeSecurityDepositRepository()
      ..authChanges = Stream.value('tenant-1')
      ..depositStream = Stream.value(null);

    await tester.pumpWidget(
      MaterialApp(
        home: TenantSecurityDepositScreen(
          leaseId: 'lease-1',
          repository: repository,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('No security-deposit requirement exists for this lease.'),
      findsOneWidget,
    );
    expect(find.text('No deposit installments submitted yet.'), findsNothing);
  });

  testWidgets('tenant submits an installment in integer paise with proof', (
    tester,
  ) async {
    final repository = _FakeSecurityDepositRepository()
      ..authChanges = Stream.value('tenant-1')
      ..depositStream = Stream.value(
        _deposit(status: 'unpaid', pendingAttemptId: null),
      ).asBroadcastStream();

    await tester.pumpWidget(
      MaterialApp(
        home: TenantSecurityDepositScreen(
          leaseId: 'lease-1',
          repository: repository,
          loadPropertyDetails: (_) async => {
            'upiId': 'owner@bank',
            'upiQrImageUrl': 'https://example.com/property-qr.png',
            'upiDisplayName': 'Property Owner',
          },
          pickProof: () async => PickedSecurityDepositProof(
            name: 'receipt.png',
            bytes: Uint8List.fromList([1, 2, 3]),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('deposit-installment-amount')),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(
      find.byKey(const Key('deposit-installment-amount')),
      '500.00',
    );
    await tester.scrollUntilVisible(
      find.byKey(const Key('deposit-utr-reference')),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(
      find.byKey(const Key('deposit-utr-reference')),
      'UTR123456',
    );
    await tester.scrollUntilVisible(
      find.byKey(const Key('pick-deposit-proof')),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('pick-deposit-proof')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('confirm-upi-recipient')),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('confirm-upi-recipient')));
    await tester.pump();
    await tester.scrollUntilVisible(
      find.byKey(const Key('submit-deposit-proof')),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('submit-deposit-proof')));
    await tester.pumpAndSettle();

    expect(repository.preparedLeaseId, 'lease-1');
    expect(repository.uploadedBytes, [1, 2, 3]);
    expect(repository.submittedAmountPaise, 50000);
    expect(repository.submittedTransactionRef, 'UTR123456');
    expect(
      find.text('Deposit proof submitted for landlord verification.'),
      findsOneWidget,
    );
  });

  testWidgets('tenant sees a recoverable error for a failed deposit query', (
    tester,
  ) async {
    final repository = _FakeSecurityDepositRepository()
      ..authChanges = Stream.value('tenant-1')
      ..depositStream = Stream.error(
        StateError('The authenticated account changed.'),
      );

    await tester.pumpWidget(
      MaterialApp(
        home: TenantSecurityDepositScreen(
          leaseId: 'lease-1',
          repository: repository,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('The authenticated account changed.'), findsOneWidget);
    expect(find.byKey(const Key('refresh-security-deposit')), findsOneWidget);
  });

  testWidgets('landlord can verify a pending deposit installment', (
    tester,
  ) async {
    final repository = _FakeSecurityDepositRepository()
      ..landlordDeposits = Stream.value([_deposit()])
      ..pendingAttempts = Stream.value([_attempt()]);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LandlordSecurityDepositScreen(repository: repository),
        ),
      ),
    );
    await tester.pump();
    await tester.ensureVisible(
      find.byKey(const Key('verify-deposit-attempt-1')),
    );
    await tester.tap(find.byKey(const Key('verify-deposit-attempt-1')));
    await tester.pump();

    expect(repository.reviewedAttemptId, 'attempt-1');
    expect(repository.reviewDecision, 'accept');
    expect(find.text('Deposit installment verified.'), findsOneWidget);
  });
}

class _FakeSecurityDepositRepository implements SecurityDepositRepository {
  Stream<String?> authChanges = Stream.value('tenant-1');
  Stream<SecurityDepositSummary?> depositStream = Stream.value(null)
      .asBroadcastStream();
  Stream<List<SecurityDepositAttempt>> tenantAttempts = Stream.value(
    <SecurityDepositAttempt>[],
  ).asBroadcastStream();
  Stream<List<SecurityDepositSummary>> landlordDeposits = Stream.value(
    <SecurityDepositSummary>[],
  ).asBroadcastStream();
  Stream<List<SecurityDepositAttempt>> pendingAttempts = Stream.value(
    <SecurityDepositAttempt>[],
  ).asBroadcastStream();
  String? reviewedAttemptId;
  String? reviewDecision;
  String? preparedLeaseId;
  List<int>? uploadedBytes;
  int? submittedAmountPaise;
  String? submittedTransactionRef;

  @override
  String get authenticatedUid => 'tenant-1';

  @override
  Stream<String?> get authenticatedUserChanges => authChanges;

  @override
  Stream<SecurityDepositSummary?> watchDeposit(String leaseId) => depositStream;

  @override
  Stream<List<SecurityDepositAttempt>> watchTenantAttempts(String leaseId) =>
      tenantAttempts;

  @override
  Stream<List<SecurityDepositSummary>> watchLandlordDeposits() =>
      landlordDeposits;

  @override
  Stream<List<SecurityDepositAttempt>> watchPendingLandlordAttempts() =>
      pendingAttempts;

  @override
  Future<PreparedSecurityDepositUpload> prepareProofUpload({
    required String leaseId,
    required String idempotencyKey,
    required String format,
    required int bytes,
  }) async {
    preparedLeaseId = leaseId;
    return PreparedSecurityDepositUpload(
      uploadIntentId: 'upload-intent-1',
      uploadUri: Uri.https('example.com', '/upload'),
      uploadToken: 'scoped-token',
    );
  }

  @override
  Future<void> uploadProof({
    required PreparedSecurityDepositUpload permission,
    required Uint8List bytes,
    required String format,
  }) async {
    uploadedBytes = bytes.toList();
  }

  @override
  Future<Map<String, dynamic>> submit({
    required String leaseId,
    required String uploadIntentId,
    required String idempotencyKey,
    required int amountPaise,
    required String transactionRef,
  }) async {
    submittedAmountPaise = amountPaise;
    submittedTransactionRef = transactionRef;
    return {'success': true, 'status': 'pending_verification'};
  }

  @override
  Future<void> review({
    required String attemptId,
    required String decision,
    String? rejectionReason,
  }) async {
    reviewedAttemptId = attemptId;
    reviewDecision = decision;
  }
}

SecurityDepositSummary _deposit({
  String status = 'pending_verification',
  String? pendingAttemptId = 'attempt-1',
}) => SecurityDepositSummary(
  leaseId: 'lease-1',
  tenantId: 'tenant-1',
  landlordId: 'landlord-1',
  propertyId: 'property-1',
  unitId: 'unit-1',
  amountRequiredPaise: 100000,
  amountVerifiedPaise: 0,
  status: status,
  pendingAttemptId: pendingAttemptId,
  tenantName: 'Tenant One',
  propertyName: 'Property One',
  roomNumber: 'A1',
);

SecurityDepositAttempt _attempt() => SecurityDepositAttempt(
  id: 'attempt-1',
  leaseId: 'lease-1',
  tenantId: 'tenant-1',
  landlordId: 'landlord-1',
  propertyId: 'property-1',
  unitId: 'unit-1',
  amountPaise: 25000,
  transactionRef: 'UTR123456',
  status: 'pending_verification',
  submittedAt: DateTime.utc(2026, 11, 20),
  proofUrl: 'https://example.com/proof.png',
  tenantName: 'Tenant One',
  propertyName: 'Property One',
  roomNumber: 'A1',
);
