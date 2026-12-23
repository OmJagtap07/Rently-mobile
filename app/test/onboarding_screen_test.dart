import 'package:app/auth/onboarding_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('role dropdown fits a narrow screen and allows role selection', (
    tester,
  ) async {
    String role = 'tenant';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 142,
              child: StatefulBuilder(
                builder: (context, setState) => OnboardingRoleDropdown(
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
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    expect(find.text('Landlord (Managing properties)'), findsOneWidget);
    await tester.tap(find.text('Landlord (Managing properties)'));
    await tester.pumpAndSettle();

    expect(role, 'landlord');
    expect(find.text('Landlord'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
