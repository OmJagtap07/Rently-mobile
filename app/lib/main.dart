import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'firebase_options.dart';
import 'auth/auth_gate.dart';
import 'design_system/rently_theme.dart';
import 'notifications/notification_service.dart';
import 'notifications/notification_message_handler.dart';
import 'services/tenant_invite_links.dart';

const _useFirebaseEmulators = bool.fromEnvironment(
  'USE_FIREBASE_EMULATORS',
  defaultValue: false,
);
const _firebaseEmulatorHost = String.fromEnvironment(
  'FIREBASE_EMULATOR_HOST',
  defaultValue: 'localhost',
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  late final FirebaseOptions options;

  try {
    options = DefaultFirebaseOptions.currentPlatform;
  } on UnsupportedError catch (error) {
    runApp(
      FirebaseConfigurationRequiredApp(message: error.message ?? '$error'),
    );
    return;
  }

  // Initialize Firebase exactly once.
  await Firebase.initializeApp(options: options);

  // Emulator use is opt-in so a physical device does not try to connect to
  // itself at localhost during an ordinary debug run.
  if (kDebugMode && _useFirebaseEmulators) {
    await FirebaseAuth.instance.useAuthEmulator(
      _firebaseEmulatorHost,
      9099,
      automaticHostMapping: false,
    );

    FirebaseFirestore.instance.useFirestoreEmulator(
      _firebaseEmulatorHost,
      8080,
      automaticHostMapping: false,
    );

    FirebaseFunctions.instance.useFunctionsEmulator(
      _firebaseEmulatorHost,
      5001,
      automaticHostMapping: false,
    );

    debugPrint('Connected to Firebase emulators at $_firebaseEmulatorHost');
  }

  await NotificationService.instance.initialize();

  runApp(const RentlyApp());
}

class RentlyApp extends StatefulWidget {
  const RentlyApp({super.key});

  @override
  State<RentlyApp> createState() => _RentlyAppState();
}

class _RentlyAppState extends State<RentlyApp> {
  final AppLinks _appLinks = AppLinks();
  StreamSubscription<Uri>? _inviteLinkSubscription;
  String? _pendingJoinCode;

  @override
  void initState() {
    super.initState();
    _inviteLinkSubscription = _appLinks.uriLinkStream.listen(
      _handleInviteLink,
      onError: (Object error, StackTrace stackTrace) {
        debugPrint('Tenant invite link listener failed: $error');
        debugPrintStack(stackTrace: stackTrace);
      },
    );
    unawaited(_loadInitialInviteLink());
  }

  Future<void> _loadInitialInviteLink() async {
    try {
      final initialLink = await _appLinks.getInitialLink();
      if (initialLink != null) _handleInviteLink(initialLink);
      if (_pendingJoinCode == null) {
        final latestLink = await _appLinks.getLatestLink();
        if (latestLink != null) _handleInviteLink(latestLink);
      }
    } on Exception catch (error, stackTrace) {
      debugPrint('Could not read the initial tenant invite link: $error');
      debugPrintStack(stackTrace: stackTrace);
    }
  }

  void _handleInviteLink(Uri uri) {
    final code = tenantJoinCodeFromUri(uri);
    if (code == null || !mounted || code == _pendingJoinCode) return;
    setState(() => _pendingJoinCode = code);
  }

  void _consumeJoinCode(String code) {
    if (_pendingJoinCode != code) return;
    setState(() => _pendingJoinCode = null);
  }

  @override
  void dispose() {
    unawaited(_inviteLinkSubscription?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Rently',
      debugShowCheckedModeBanner: false,
      theme: RentlyTheme.light,
      themeMode: ThemeMode.light,
      home: AuthGate(
        pendingJoinCode: _pendingJoinCode,
        onJoinCodeConsumed: _consumeJoinCode,
      ),
      builder: (context, child) =>
          _NotificationFeedbackHost(child: child ?? const SizedBox.shrink()),
    );
  }
}

class FirebaseConfigurationRequiredApp extends StatelessWidget {
  const FirebaseConfigurationRequiredApp({required this.message, super.key});

  final String message;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Rently setup required',
      theme: RentlyTheme.light,
      themeMode: ThemeMode.light,
      home: Scaffold(
        appBar: AppBar(title: const Text('Firebase setup required')),
        body: Padding(
          padding: const EdgeInsets.all(24),
          child: ListView(
            children: [
              Text(message),
              const SizedBox(height: 16),
              const Text(
                'Register this app in Firebase Console using the iOS bundle '
                'identifier from the Runner Xcode target, then add the '
                'downloaded GoogleService-Info.plist to ios/Runner. Run '
                'FlutterFire configuration again with the real iOS app '
                'credentials. For push, enable the Push Notifications and '
                'Background Modes capabilities and configure an APNs '
                'authentication key in Firebase Console.',
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NotificationFeedbackHost extends StatefulWidget {
  const _NotificationFeedbackHost({required this.child});

  final Widget child;

  @override
  State<_NotificationFeedbackHost> createState() =>
      _NotificationFeedbackHostState();
}

class _NotificationFeedbackHostState extends State<_NotificationFeedbackHost> {
  StreamSubscription<NotificationMessageEvent>? _foregroundSubscription;
  StreamSubscription<NotificationMessageEvent>? _openedSubscription;

  @override
  void initState() {
    super.initState();
    final service = NotificationService.instance;
    _foregroundSubscription = service.foregroundEvents.listen(
      _showNotificationFeedback,
    );
    _openedSubscription = service.openedEvents.listen(
      _showNotificationFeedback,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(service.handleInitialMessage());
    });
  }

  @override
  void dispose() {
    final foregroundSubscription = _foregroundSubscription;
    final openedSubscription = _openedSubscription;
    if (foregroundSubscription != null) {
      unawaited(foregroundSubscription.cancel());
    }
    if (openedSubscription != null) {
      unawaited(openedSubscription.cancel());
    }
    super.dispose();
  }

  void _showNotificationFeedback(NotificationMessageEvent event) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    final message = event.title ?? event.body ?? 'Notification received';
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
