import 'package:app/auth/onboarding_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('role cards fit narrow screens and allow role selection', (
    tester,
  ) async {
    String role = 'landlord';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              child: StatefulBuilder(
                builder: (context, setState) => OnboardingRoleSelector(
                  role: role,
                  onChanged: (value) => setState(() => role = value),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('onboarding-role-tenant')));
    await tester.pumpAndSettle();

    expect(role, 'tenant');
    expect(find.text('Landlord'), findsOneWidget);
    expect(find.text('Tenant'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
