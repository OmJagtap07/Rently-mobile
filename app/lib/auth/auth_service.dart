import '../services/backend.dart';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../notifications/notification_service.dart';

abstract interface class AuthenticationService {
  Future<UserCredential> registerWithEmail(String email, String password);

  Future<UserCredential> signInWithEmail(String email, String password);

  Future<UserCredential?> signInWithGoogle();

  Future<void> sendPasswordResetEmail(String email);

  Future<void> sendEmailVerification();

  Future<bool> reloadCurrentUser();

  Future<void> signOut();
}

class AuthService implements AuthenticationService {
  AuthService({FirebaseAuth? auth, FirebaseFunctions? functions})
    : _auth = auth ?? FirebaseAuth.instance,
      _functions = functions ?? FirebaseFunctions.instance;

  final FirebaseAuth _auth;
  final FirebaseFunctions _functions;

  static Future<void>? _googleInitialization;

  static Future<void> initializeGoogleSignIn() async {
    if (kIsWeb) return;
    _googleInitialization ??= GoogleSignIn.instance.initialize();
    await _googleInitialization;
  }

  @override
  Future<UserCredential> registerWithEmail(
    String email,
    String password,
  ) async {
    final credential = await _auth.createUserWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
    final user = credential.user;
    if (user == null) {
      throw StateError('Firebase did not return the newly created user.');
    }
    await user.sendEmailVerification();
    return credential;
  }

  @override
  Future<UserCredential> signInWithEmail(String email, String password) {
    return _auth.signInWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
  }

  @override
  Future<UserCredential?> signInWithGoogle() async {
    if (kIsWeb) {
      return _auth.signInWithPopup(GoogleAuthProvider());
    }

    await initializeGoogleSignIn();
    try {
      final googleUser = await GoogleSignIn.instance.authenticate();
      final idToken = googleUser.authentication.idToken;
      if (idToken == null || idToken.isEmpty) {
        throw StateError('Google did not return an ID token.');
      }
      return await _auth.signInWithCredential(
        GoogleAuthProvider.credential(idToken: idToken),
      );
    } on GoogleSignInException catch (error) {
      if (error.code == GoogleSignInExceptionCode.canceled) return null;
      rethrow;
    }
  }

  @override
  Future<void> sendPasswordResetEmail(String email) {
    return _auth.sendPasswordResetEmail(email: email.trim());
  }

  @override
  Future<void> sendEmailVerification() async {
    final user = _auth.currentUser;
    if (user == null) {
      throw StateError('Sign in before requesting email verification.');
    }
    if (user.emailVerified) return;
    await user.sendEmailVerification();
  }

  @override
  Future<bool> reloadCurrentUser() async {
    final user = _auth.currentUser;
    if (user == null) return false;
    await user.reload();
    final refreshedUser = _auth.currentUser;
    if (refreshedUser == null || !refreshedUser.emailVerified) return false;
    await refreshedUser.getIdToken(true);
    return true;
  }

  Future<void> completeOnboarding({
    required String role,
    required String fullName,
    required String phone,
  }) async {
    final callable = _functions.backendCallable('completeOnboarding');
    await callable.call({'role': role, 'fullName': fullName, 'phone': phone});
    await _auth.currentUser?.getIdToken(true);
  }

  @override
  Future<void> signOut() async {
    try {
      await NotificationService.instance.unregisterCurrentToken();
    } catch (error) {
      debugPrint('Device-token cleanup will be retried after sign-in: $error');
    }

    if (!kIsWeb && _googleInitialization != null) {
      try {
        await GoogleSignIn.instance.signOut();
      } finally {
        await _auth.signOut();
      }
    } else {
      await _auth.signOut();
    }
  }
}
