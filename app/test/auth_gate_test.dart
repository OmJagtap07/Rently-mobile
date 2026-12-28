import 'package:app/auth/auth_gate.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Firestore error offers retry and sign out actions', (
    tester,
  ) async {
    var retryCalls = 0;
    var signOutCalls = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: FirestoreProfileErrorScreen(
          error: FirebaseException(
            plugin: 'cloud_firestore',
            code: 'unavailable',
          ),
          onRetry: () => retryCalls++,
          onSignOut: () => signOutCalls++,
        ),
      ),
    );

    expect(find.text('Could not load your account'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    expect(find.text('Sign out'), findsOneWidget);

    await tester.tap(find.byKey(const Key('retry-firestore-profile')));
    await tester.tap(find.byKey(const Key('sign-out-firestore-profile')));

    expect(retryCalls, 1);
    expect(signOutCalls, 1);
  });
}
