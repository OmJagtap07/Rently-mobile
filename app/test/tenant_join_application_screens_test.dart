import 'package:app/dashboards/tenant/tenant_join_application_screens.dart';
import 'package:app/models/tenant_join_application.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('opens the application for a valid invite link automatically', (
    tester,
  ) async {
    String? appliedCode;
    String? resolvedCode;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: TenantJoinPropertyScreen(
              initialJoinCode: 'abcd2345',
              onInitialJoinCodeApplied: (code) => appliedCode = code,
              resolveProperty: (code) async {
                resolvedCode = code;
                return {
                  'propertyId': 'property-invite',
                  'name': 'Invite Property',
                  'address': 'Bengaluru',
                };
              },
              submitApplication: (_, _) async => 'unused',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(resolvedCode, 'ABCD2345');
    expect(appliedCode, 'ABCD2345');
    expect(find.text('Apply for Rent'), findsOneWidget);
    expect(find.text('Invite Property'), findsOneWidget);
  });

  testWidgets('resolves a code and opens the live property application', (
    tester,
  ) async {
    String? resolvedCode;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: TenantJoinPropertyScreen(
              resolveProperty: (code) async {
                resolvedCode = code;
                return {
                  'propertyId': 'property-live',
                  'name': 'Live Garden Apartments',
                  'address': 'Indiranagar, Bengaluru',
                };
              },
              submitApplication: (_, _) async => 'request-live',
            ),
          ),
        ),
      ),
    );

    await tester.enterText(
      find.byKey(const Key('tenant-property-code')),
      'abcd1234',
    );
    await tester.tap(find.byKey(const Key('tenant-continue-to-application')));
    await tester.pumpAndSettle();

    expect(resolvedCode, 'ABCD1234');
    expect(find.text('Apply for Rent'), findsOneWidget);
    expect(find.text('Live Garden Apartments'), findsOneWidget);
    expect(find.text('Indiranagar, Bengaluru'), findsOneWidget);
    expect(
      find.text('Unit and rent details are confirmed after landlord review.'),
      findsOneWidget,
    );
  });

  testWidgets('keeps an invite pending when lookup fails and allows retry', (
    tester,
  ) async {
    var shouldFail = true;
    String? consumedCode;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: TenantJoinPropertyScreen(
              initialJoinCode: 'ABCD2345',
              onInitialJoinCodeApplied: (code) => consumedCode = code,
              resolveProperty: (_) async {
                if (shouldFail) {
                  shouldFail = false;
                  throw StateError('Could not verify invite yet.');
                }
                return {
                  'propertyId': 'property-retry',
                  'name': 'Retry Property',
                };
              },
              submitApplication: (_, _) async => 'unused',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Could not verify invite yet.'), findsOneWidget);
    expect(consumedCode, isNull);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('tenant-property-code')))
          .controller
          ?.text,
      'ABCD2345',
    );

    await tester.tap(find.byKey(const Key('tenant-continue-to-application')));
    await tester.pumpAndSettle();

    expect(consumedCode, 'ABCD2345');
    expect(find.text('Apply for Rent'), findsOneWidget);
  });

  testWidgets('submits the entered tenant application details', (tester) async {
    String? submittedPropertyId;
    TenantJoinApplication? submittedApplication;

    await tester.pumpWidget(
      MaterialApp(
        home: TenantRentApplicationScreen(
          property: const {
            'propertyId': 'property-live',
            'name': 'Live Garden Apartments',
            'address': 'Indiranagar, Bengaluru',
          },
          onSubmit: (propertyId, application) async {
            submittedPropertyId = propertyId;
            submittedApplication = application;
            return 'request-live';
          },
          initialTenantName: 'Asha Tenant',
          initialTenantPhone: '9876543210',
        ),
      ),
    );

    await tester.ensureVisible(find.byKey(const Key('tenant-people-2')));
    await tester.tap(find.byKey(const Key('tenant-people-2')));
    await tester.ensureVisible(find.text('Student'));
    await tester.tap(find.text('Student'));

    await tester.scrollUntilVisible(
      find.byKey(const Key('tenant-application-organization')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(
      find.byKey(const Key('tenant-application-organization')),
      'Example University',
    );
    await tester.scrollUntilVisible(
      find.byKey(const Key('tenant-application-note')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(
      find.byKey(const Key('tenant-application-note')),
      'I am looking to move next month.',
    );
    await tester.tap(find.byKey(const Key('tenant-application-submit')));
    await tester.pumpAndSettle();

    expect(submittedPropertyId, 'property-live');
    expect(submittedApplication, isNotNull);
    expect(submittedApplication!.fullName, 'Asha Tenant');
    expect(submittedApplication!.phoneNumber, '9876543210');
    expect(submittedApplication!.peopleStaying, '2');
    expect(submittedApplication!.occupation, 'student');
    expect(submittedApplication!.organizationName, 'Example University');
    expect(submittedApplication!.message, 'I am looking to move next month.');
    expect(find.text('Application Submitted'), findsOneWidget);
  });

  testWidgets('shows code lookup errors without advancing', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: TenantJoinPropertyScreen(
              resolveProperty: (_) async {
                throw StateError('No active property matches this code.');
              },
              submitApplication: (_, _) async => 'unused',
            ),
          ),
        ),
      ),
    );

    await tester.enterText(
      find.byKey(const Key('tenant-property-code')),
      'ABCD1234',
    );
    await tester.tap(find.byKey(const Key('tenant-continue-to-application')));
    await tester.pumpAndSettle();

    expect(find.text('No active property matches this code.'), findsOneWidget);
    expect(find.text('Apply for Rent'), findsNothing);
  });
}
