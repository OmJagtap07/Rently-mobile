import 'dart:async';

import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

import 'auth_flow.dart';
import 'auth_service.dart';
import 'email_verification_screen.dart';
import 'onboarding_screen.dart';
import '../dashboards/landlord_dashboard_screen.dart';
import '../dashboards/tenant_dashboard_screen.dart';

class AuthGate extends StatefulWidget {
  const AuthGate({this.pendingJoinCode, this.onJoinCodeConsumed, super.key});

  final String? pendingJoinCode;
  final ValueChanged<String>? onJoinCodeConsumed;

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  // Key to force rebuild of the stream builder when onboarding completes
  Key _gateKey = UniqueKey();

  void _reloadGate() {
    setState(() {
      _gateKey = UniqueKey();
    });
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      key: _gateKey,
      stream: FirebaseAuth.instance.idTokenChanges(),
      builder: (context, authSnapshot) {
        if (authSnapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }

        final user = authSnapshot.data;
        if (user == null) {
          return const AuthFlow();
        }
        if (!user.emailVerified) {
          return EmailVerificationScreen(
            key: ValueKey('verify-email-${user.uid}'),
            email: user.email,
            onSignOut: () => unawaited(AuthService().signOut()),
          );
        }

        return _AuthenticatedUserGate(
          key: ValueKey(user.uid),
          user: user,
          onOnboarded: _reloadGate,
          pendingJoinCode: widget.pendingJoinCode,
          onJoinCodeConsumed: widget.onJoinCodeConsumed,
        );
      },
    );
  }
}

class _AuthenticatedUserGate extends StatefulWidget {
  const _AuthenticatedUserGate({
    required this.user,
    required this.onOnboarded,
    required this.pendingJoinCode,
    required this.onJoinCodeConsumed,
    super.key,
  });

  final User user;
  final VoidCallback onOnboarded;
  final String? pendingJoinCode;
  final ValueChanged<String>? onJoinCodeConsumed;

  @override
  State<_AuthenticatedUserGate> createState() => _AuthenticatedUserGateState();
}

class _AuthenticatedUserGateState extends State<_AuthenticatedUserGate> {
  late Future<DocumentSnapshot<Map<String, dynamic>>> _userDocument =
      _loadUserDocument();

  Future<DocumentSnapshot<Map<String, dynamic>>> _loadUserDocument() =>
      FirebaseFirestore.instance.collection('users').doc(widget.user.uid).get();

  void _retry() {
    setState(() => _userDocument = _loadUserDocument());
  }

  Future<void> _signOut() async {
    try {
      await AuthService().signOut();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Could not sign out: $error')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      future: _userDocument,
      builder: (context, userDocSnapshot) {
        if (userDocSnapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }

        if (userDocSnapshot.hasError) {
          return FirestoreProfileErrorScreen(
            error: userDocSnapshot.error!,
            onRetry: _retry,
            onSignOut: () => unawaited(_signOut()),
          );
        }

        final document = userDocSnapshot.data;
        if (document != null && document.exists) {
          final role = document.data()?['role'] as String?;
          if (role == 'landlord') {
            return LandlordDashboardScreen(
              key: ValueKey(widget.user.uid),
              landlordId: widget.user.uid,
            );
          }
          if (role == 'tenant') {
            return TenantDashboardScreen(
              initialJoinCode: widget.pendingJoinCode,
              onJoinCodeConsumed: widget.onJoinCodeConsumed,
            );
          }
          return const Scaffold(
            body: Center(child: Text('Unknown role in user document.')),
          );
        }

        return OnboardingScreen(
          onOnboarded: widget.onOnboarded,
          isTenantInvite: widget.pendingJoinCode != null,
        );
      },
    );
  }
}

class FirestoreProfileErrorScreen extends StatelessWidget {
  const FirestoreProfileErrorScreen({
    required this.error,
    required this.onRetry,
    required this.onSignOut,
    super.key,
  });

  final Object error;
  final VoidCallback onRetry;
  final VoidCallback onSignOut;

  String get _message {
    final currentError = error;
    if (currentError is FirebaseException &&
        currentError.code == 'unavailable') {
      return 'Rently could not connect to your account data. Check your '
          'internet connection and try again.';
    }
    return 'Rently could not load your account data. Please try again or '
        'sign out and choose another account.';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.cloud_off_outlined,
                  size: 56,
                  color: theme.colorScheme.error,
                ),
                const SizedBox(height: 20),
                Text(
                  'Could not load your account',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineSmall,
                ),
                const SizedBox(height: 12),
                Text(_message, textAlign: TextAlign.center),
                const SizedBox(height: 24),
                FilledButton.icon(
                  key: const Key('retry-firestore-profile'),
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Try again'),
                ),
                const SizedBox(height: 8),
                TextButton.icon(
                  key: const Key('sign-out-firestore-profile'),
                  onPressed: onSignOut,
                  icon: const Icon(Icons.logout),
                  label: const Text('Sign out'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
