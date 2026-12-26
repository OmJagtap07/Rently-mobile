import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import 'auth_layout.dart';
import 'auth_service.dart';

class EmailVerificationScreen extends StatefulWidget {
  const EmailVerificationScreen({
    required this.email,
    required this.onSignOut,
    this.authService,
    super.key,
  });

  final String? email;
  final VoidCallback onSignOut;
  final AuthenticationService? authService;

  @override
  State<EmailVerificationScreen> createState() =>
      _EmailVerificationScreenState();
}

class _EmailVerificationScreenState extends State<EmailVerificationScreen>
    with WidgetsBindingObserver {
  late final AuthenticationService _authService =
      widget.authService ?? AuthService();
  Timer? _cooldownTimer;
  int _resendCooldownSeconds = 0;
  bool _checking = false;
  bool _sending = false;
  String? _message;
  bool _messageIsError = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cooldownTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_checkVerification());
    }
  }

  Future<void> _checkVerification() async {
    if (_checking) return;
    setState(() {
      _checking = true;
      _message = null;
    });
    try {
      final verified = await _authService.reloadCurrentUser();
      if (!mounted) return;
      setState(() {
        _message = verified
            ? 'Your email is verified. Loading your account...'
            : 'We have not received verification yet. Open the link in your '
                  'email, then check again.';
        _messageIsError = false;
      });
    } on FirebaseAuthException catch (error) {
      if (!mounted) return;
      setState(() {
        _message = _friendlyAuthError(error);
        _messageIsError = true;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _message = 'Could not check verification status: $error';
        _messageIsError = true;
      });
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _resendVerification() async {
    if (_sending || _resendCooldownSeconds > 0) return;
    setState(() {
      _sending = true;
      _message = null;
    });
    try {
      await _authService.sendEmailVerification();
      if (!mounted) return;
      setState(() {
        _message =
            'Verification email sent to ${widget.email ?? 'your email'}.';
        _messageIsError = false;
        _resendCooldownSeconds = 30;
      });
      _cooldownTimer?.cancel();
      _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted) {
          timer.cancel();
          return;
        }
        setState(() {
          _resendCooldownSeconds--;
          if (_resendCooldownSeconds <= 0) timer.cancel();
        });
      });
    } on FirebaseAuthException catch (error) {
      if (!mounted) return;
      setState(() {
        _message = _friendlyAuthError(error);
        _messageIsError = true;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _message = 'Could not send verification email: $error';
        _messageIsError = true;
      });
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  String _friendlyAuthError(FirebaseAuthException error) =>
      switch (error.code) {
        'too-many-requests' =>
          'Too many requests. Wait a little before trying again.',
        'network-request-failed' =>
          'Check your internet connection and try again.',
        'user-not-found' => 'This account could not be found. Sign in again.',
        _ => error.message ?? 'Authentication failed. Please try again.',
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AuthLayout(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Icon(
            Icons.mark_email_unread_outlined,
            size: 56,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(height: 24),
          Text(
            'Verify your email',
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Verify your email before continuing to profile setup. Check your '
            'inbox and spam folder for a message from Firebase. If it has not '
            'arrived, tap Resend verification email below.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 24),
          FilledButton(
            key: const Key('check-email-verification'),
            onPressed: _checking ? null : _checkVerification,
            child: _checking
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text("I've verified my email"),
          ),
          const SizedBox(height: 8),
          TextButton(
            key: const Key('resend-verification-email'),
            onPressed: _sending || _resendCooldownSeconds > 0
                ? null
                : _resendVerification,
            child: Text(
              _resendCooldownSeconds > 0
                  ? 'Resend available in ${_resendCooldownSeconds}s'
                  : _sending
                  ? 'Sending...'
                  : 'Resend verification email',
            ),
          ),
          if (_message != null) ...[
            const SizedBox(height: 12),
            Text(
              _message!,
              key: const Key('email-verification-message'),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: _messageIsError
                    ? theme.colorScheme.error
                    : theme.colorScheme.primary,
              ),
            ),
          ],
          const SizedBox(height: 20),
          OutlinedButton(
            key: const Key('sign-out-unverified-account'),
            onPressed: widget.onSignOut,
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
  }
}
