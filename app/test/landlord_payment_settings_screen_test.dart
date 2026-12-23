import 'package:app/dashboards/landlord/landlord_payment_settings_screen.dart';
import 'package:app/models/landlord_profile.dart';
import 'package:app/services/landlord_payment_profile_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('loads and saves landlord UPI profile details', (tester) async {
    final repository = _PaymentProfileRepository();
    await tester.pumpWidget(
      MaterialApp(
        home: LandlordPaymentSettingsScreen(
          landlordId: 'landlord-current',
          repository: repository,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('landlord-profile-upi-id')),
      'owner-2026@bank',
    );
    await tester.enterText(
      find.byKey(const Key('landlord-profile-upi-payee-name')),
      'Rently Owner',
    );
    await tester.tap(find.byKey(const Key('save-landlord-payment-settings')));
    await tester.pumpAndSettle();

    expect(repository.savedUpiId, 'owner-2026@bank');
    expect(repository.savedPayeeName, 'Rently Owner');
    expect(find.text('Payment details saved.'), findsOneWidget);
  });

  testWidgets('rejects invalid UPI IDs before saving', (tester) async {
    final repository = _PaymentProfileRepository();
    await tester.pumpWidget(
      MaterialApp(
        home: LandlordPaymentSettingsScreen(
          landlordId: 'landlord-current',
          repository: repository,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('landlord-profile-upi-id')),
      'invalid-upi',
    );
    await tester.enterText(
      find.byKey(const Key('landlord-profile-upi-payee-name')),
      'Rently Owner',
    );
    await tester.tap(find.byKey(const Key('save-landlord-payment-settings')));
    await tester.pumpAndSettle();

    expect(
      find.text('Enter a valid UPI ID, such as name@bank'),
      findsOneWidget,
    );
    expect(repository.savedUpiId, isNull);
  });
}

class _PaymentProfileRepository implements LandlordPaymentProfileRepository {
  String? savedUpiId;
  String? savedPayeeName;

  @override
  Stream<LandlordProfile?> watchLandlordProfile(String landlordId) =>
      Stream<LandlordProfile?>.value(
        const LandlordProfile(
          uid: 'landlord-current',
          fullName: 'Rently Owner',
          upiId: '',
          upiPayeeName: '',
        ),
      );

  @override
  Stream<LandlordPaymentProfile?> watchPropertyPaymentProfile(
    String propertyId,
  ) => const Stream<LandlordPaymentProfile?>.empty();

  @override
  Future<String> fetchLandlordContactForTenant(String propertyId) async =>
      '9876543210';

  @override
  Future<void> savePaymentDetails({
    required String landlordId,
    required String upiId,
    required String upiPayeeName,
  }) async {
    savedUpiId = upiId.trim();
    savedPayeeName = upiPayeeName.trim();
  }
}
