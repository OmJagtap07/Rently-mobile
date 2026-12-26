import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app/auth/auth_service.dart';
import 'package:app/auth/email_verification_screen.dart';
import 'package:app/auth/login_screen.dart';
import 'package:app/auth/register_screen.dart';

class _FakeAuthenticationService implements AuthenticationService {
  int resendCalls = 0;
  int reloadCalls = 0;
  int googleSignInCalls = 0;
  String? passwordResetEmail;
  bool verified = false;

  @override
  Future<void> sendEmailVerification() async {
    resendCalls++;
  }

  @override
  Future<bool> reloadCurrentUser() async {
    reloadCalls++;
    return verified;
  }

  @override
  Future<void> sendPasswordResetEmail(String email) async {
    passwordResetEmail = email;
  }

  @override
  Future<UserCredential?> signInWithGoogle() async {
    googleSignInCalls++;
    return null;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('resends verification email and shows confirmation', (
    tester,
  ) async {
    final service = _FakeAuthenticationService();

    await tester.pumpWidget(
      MaterialApp(
        home: EmailVerificationScreen(
          email: 'tenant@example.com',
          onSignOut: () {},
          authService: service,
        ),
      ),
    );

    expect(
      find.text(
        'Verify your email before continuing to profile setup. Check your '
        'inbox and spam folder for a message from Firebase. If it has not '
        'arrived, tap Resend verification email below.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('We sent a verification link'), findsNothing);

    await tester.tap(find.byKey(const Key('resend-verification-email')));
    await tester.pump();

    expect(service.resendCalls, 1);
    expect(
      find.text('Verification email sent to tenant@example.com.'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<TextButton>(
            find.byKey(const Key('resend-verification-email')),
          )
          .onPressed,
      isNull,
    );
  });

  testWidgets('reloads verification state on request', (tester) async {
    final service = _FakeAuthenticationService()..verified = true;

    await tester.pumpWidget(
      MaterialApp(
        home: EmailVerificationScreen(
          email: 'tenant@example.com',
          onSignOut: () {},
          authService: service,
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('check-email-verification')));
    await tester.pump();

    expect(service.reloadCalls, 1);
    expect(
      find.text('Your email is verified. Loading your account...'),
      findsOneWidget,
    );
  });

  testWidgets('sends password reset to the entered email', (tester) async {
    final service = _FakeAuthenticationService();

    await tester.pumpWidget(
      MaterialApp(
        home: LoginScreen(onToggle: () {}, authService: service),
      ),
    );
    await tester.enterText(
      find.byType(TextFormField).first,
      'tenant@example.com',
    );
    await tester.tap(find.byKey(const Key('forgot-password')));
    await tester.pump();

    expect(service.passwordResetEmail, 'tenant@example.com');
    expect(
      find.text(
        'If an account exists for this email, a password reset link has been '
        'sent.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('Google sign-in cancellation returns the form to idle', (
    tester,
  ) async {
    final service = _FakeAuthenticationService();

    await tester.pumpWidget(
      MaterialApp(
        home: LoginScreen(onToggle: () {}, authService: service),
      ),
    );
    await tester.ensureVisible(find.text('Continue with Google'));
    await tester.tap(find.text('Continue with Google'));
    await tester.pump();

    expect(service.googleSignInCalls, 1);
    expect(
      tester
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Continue with Google'),
          )
          .onPressed,
      isNotNull,
    );
  });

  testWidgets(
    'registration screen exposes the email account and Google paths',
    (tester) async {
      final service = _FakeAuthenticationService();

      await tester.pumpWidget(
        MaterialApp(
          home: RegisterScreen(onToggle: () {}, authService: service),
        ),
      );

      expect(find.text('Create your account'), findsOneWidget);
      expect(find.text('Email Address'), findsOneWidget);
      expect(find.text('Confirm Password'), findsOneWidget);
      expect(find.text('Create Account'), findsOneWidget);
      expect(find.text('Sign up with Google'), findsOneWidget);
      expect(find.text('Already have an account?'), findsOneWidget);
    },
  );
}
