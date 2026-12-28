import 'dart:async';
import 'dart:math';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';

import '../../design_system/rently_currency.dart';
import '../../design_system/rently_theme.dart';
import '../../services/monthly_billing_repository.dart';
import '../../services/payment_app_launcher.dart';
import '../../services/property_payment_details.dart';
import '../../services/property_service.dart';
import '../../services/security_deposit_repository.dart';
import '../../services/security_deposit_utr_ocr.dart';
import '../../widgets/payment_app_picker.dart';

class PickedSecurityDepositProof {
  const PickedSecurityDepositProof({
    required this.name,
    required this.bytes,
    this.path,
  });

  final String name;
  final Uint8List bytes;
  final String? path;
}

typedef SecurityDepositProofPicker =
    Future<PickedSecurityDepositProof?> Function();
typedef SecurityDepositPropertyDetailsLoader =
    Future<Map<String, dynamic>?> Function(String propertyId);
typedef SecurityDepositProofOcrExtractor =
    Future<PaymentProofOcrResult> Function(String imagePath);

class TenantSecurityDepositScreen extends StatefulWidget {
  const TenantSecurityDepositScreen({
    required this.leaseId,
    this.initialAmountPaise,
    this.openProofUploadOnStart = false,
    this.repository,
    this.pickProof,
    this.loadPropertyDetails,
    this.extractPaymentProof,
    this.installedPaymentApps,
    this.launchPaymentApp,
    this.copyUpiId,
    this.onReturnHome,
    super.key,
  });

  final String leaseId;
  final int? initialAmountPaise;
  final bool openProofUploadOnStart;
  final SecurityDepositRepository? repository;
  final SecurityDepositProofPicker? pickProof;
  final SecurityDepositPropertyDetailsLoader? loadPropertyDetails;
  final SecurityDepositProofOcrExtractor? extractPaymentProof;
  final InstalledPaymentAppsLoader? installedPaymentApps;
  final PaymentAppOpener? launchPaymentApp;
  final PaymentIdCopier? copyUpiId;
  final VoidCallback? onReturnHome;

  @override
  State<TenantSecurityDepositScreen> createState() =>
      _TenantSecurityDepositScreenState();
}

class _TenantSecurityDepositScreenState
    extends State<TenantSecurityDepositScreen> {
  late final SecurityDepositRepository _repository =
      widget.repository ?? FirebaseSecurityDepositRepository();
  late final Stream<String?> _authChanges =
      _repository.authenticatedUserChanges;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<String?>(
      stream: _authChanges,
      builder: (context, authSnapshot) {
        if (authSnapshot.connectionState == ConnectionState.waiting &&
            !authSnapshot.hasData) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        final uid = authSnapshot.data;
        if (uid == null || uid.isEmpty) {
          return const Scaffold(
            body: Center(child: Text('Sign in to view your security deposit.')),
          );
        }
        return _TenantSecurityDepositContent(
          key: ValueKey(uid),
          leaseId: widget.leaseId,
          initialAmountPaise: widget.initialAmountPaise,
          openProofUploadOnStart: widget.openProofUploadOnStart,
          repository: _repository,
          pickProof: widget.pickProof ?? _pickProofFromGallery,
          loadPropertyDetails:
              widget.loadPropertyDetails ?? _loadPropertyDetails,
          extractPaymentProof:
              widget.extractPaymentProof ??
              SecurityDepositUtrOcr().recognizePaymentProof,
          installedPaymentApps:
              widget.installedPaymentApps ??
              PaymentAppLauncher.getInstalledApps,
          launchPaymentApp:
              widget.launchPaymentApp ?? PaymentAppLauncher.openApp,
          copyUpiId: widget.copyUpiId ?? PaymentAppLauncher.copyUpiId,
          onReturnHome: widget.onReturnHome,
        );
      },
    );
  }
}

Future<PickedSecurityDepositProof?> _pickProofFromGallery() async {
  final image = await ImagePicker().pickImage(source: ImageSource.gallery);
  if (image == null) return null;
  return PickedSecurityDepositProof(
    name: image.name,
    bytes: await image.readAsBytes(),
    path: image.path,
  );
}

Future<Map<String, dynamic>?> _loadPropertyDetails(String propertyId) async {
  final snapshot = await PropertyService().getProperty(propertyId);
  return snapshot.data();
}

class _TenantSecurityDepositContent extends StatefulWidget {
  const _TenantSecurityDepositContent({
    required this.leaseId,
    required this.initialAmountPaise,
    required this.openProofUploadOnStart,
    required this.repository,
    required this.pickProof,
    required this.loadPropertyDetails,
    required this.extractPaymentProof,
    required this.installedPaymentApps,
    required this.launchPaymentApp,
    required this.copyUpiId,
    this.onReturnHome,
    super.key,
  });

  final String leaseId;
  final int? initialAmountPaise;
  final bool openProofUploadOnStart;
  final SecurityDepositRepository repository;
  final SecurityDepositProofPicker pickProof;
  final SecurityDepositPropertyDetailsLoader loadPropertyDetails;
  final SecurityDepositProofOcrExtractor extractPaymentProof;
  final InstalledPaymentAppsLoader installedPaymentApps;
  final PaymentAppOpener launchPaymentApp;
  final PaymentIdCopier copyUpiId;
  final VoidCallback? onReturnHome;

  @override
  State<_TenantSecurityDepositContent> createState() =>
      _TenantSecurityDepositContentState();
}

class _TenantSecurityDepositContentState
    extends State<_TenantSecurityDepositContent> {
  final _amountController = TextEditingController();
  final _utrController = TextEditingController();
  final _noteController = TextEditingController();
  late Stream<SecurityDepositSummary?> _depositStream;
  late Stream<List<SecurityDepositAttempt>> _attemptsStream;
  PickedSecurityDepositProof? _proof;
  PreparedSecurityDepositUpload? _permission;
  String? _idempotencyKey;
  String? _errorMessage;
  bool _proofUploaded = false;
  bool _isSubmitting = false;
  bool _isExtractingUtr = false;
  bool _initialProofUploadRequested = false;
  double _progress = 0;
  bool _proofSubmitted = false;
  String? _utrOcrMessage;
  int? _screenshotAmountPaise;
  late DateTime _paymentDate;
  int _utrOcrRequest = 0;
  final Map<String, Future<Map<String, dynamic>?>> _propertyDetails = {};

  int? _paymentAmountPaise(SecurityDepositSummary deposit) {
    final value = _amountController.text.trim();
    return value.isEmpty ? deposit.outstandingPaise : parseRupeesToPaise(value);
  }

  Future<Map<String, dynamic>?> _propertyDetailsFor(String propertyId) =>
      _propertyDetails.putIfAbsent(
        propertyId,
        () => widget.loadPropertyDetails(propertyId),
      );

  @override
  void initState() {
    super.initState();
    final today = DateTime.now();
    _paymentDate = DateTime(today.year, today.month, today.day);
    final initialAmountPaise = widget.initialAmountPaise;
    if (initialAmountPaise != null && initialAmountPaise > 0) {
      _amountController.text = _securityDepositAmountInput(initialAmountPaise);
    }
    _watchData();
  }

  @override
  void dispose() {
    _amountController.dispose();
    _utrController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  String _securityDepositAmountInput(int amountPaise) {
    final rupees = amountPaise ~/ 100;
    final paise = amountPaise % 100;
    return paise == 0
        ? rupees.toString()
        : '$rupees.${paise.toString().padLeft(2, '0')}';
  }

  void _watchData() {
    _depositStream = widget.repository.watchDeposit(widget.leaseId);
    _attemptsStream = widget.repository.watchTenantAttempts(widget.leaseId);
  }

  void _refresh() {
    setState(_watchData);
  }

  void _resetSubmission() {
    _permission = null;
    _idempotencyKey = null;
    _proofUploaded = false;
  }

  String _newIdempotencyKey() {
    final random = Random.secure();
    final values = List<int>.generate(16, (_) => random.nextInt(256));
    values[6] = (values[6] & 0x0f) | 0x40;
    values[8] = (values[8] & 0x3f) | 0x80;
    final hex = values.map((value) => value.toRadixString(16).padLeft(2, '0'));
    final value = hex.join();
    return '${value.substring(0, 8)}-${value.substring(8, 12)}-'
        '${value.substring(12, 16)}-${value.substring(16, 20)}-'
        '${value.substring(20)}';
  }

  String _formatFromName(String name) {
    final dot = name.lastIndexOf('.');
    return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
  }

  Future<void> _selectProof() async {
    final picked = await widget.pickProof();
    if (!mounted || picked == null) return;
    final request = ++_utrOcrRequest;
    setState(() {
      _proof = picked;
      _utrController.clear();
      _screenshotAmountPaise = null;
      _errorMessage = null;
      _utrOcrMessage = null;
      _isExtractingUtr = picked.path?.isNotEmpty == true;
      _resetSubmission();
    });
    final imagePath = picked.path;
    if (imagePath == null || imagePath.isEmpty) {
      setState(() {
        _isExtractingUtr = false;
        _utrOcrMessage = "We couldn't read the UTR, please enter it.";
      });
      return;
    }

    try {
      final result = await widget.extractPaymentProof(imagePath);
      if (!mounted || request != _utrOcrRequest) return;
      setState(() {
        _isExtractingUtr = false;
        _screenshotAmountPaise = result.amountPaise;
        if (result.transactionRef != null &&
            RegExp(r'^\d{12}$').hasMatch(result.transactionRef!)) {
          _utrController.text = result.transactionRef!;
          _utrOcrMessage = 'UTR detected. Check it before submitting.';
        } else {
          _utrOcrMessage = "We couldn't read the UTR, please enter it.";
        }
      });
    } on Exception catch (error, stackTrace) {
      debugPrint('On-device UTR recognition failed: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (!mounted || request != _utrOcrRequest) return;
      setState(() {
        _isExtractingUtr = false;
        _utrOcrMessage = "We couldn't read the UTR, please enter it.";
      });
    }
  }

  Future<void> _submit(SecurityDepositSummary deposit) async {
    if (_isSubmitting) return;
    if (_isExtractingUtr) {
      setState(() => _errorMessage = 'Wait for screenshot reading to finish.');
      return;
    }
    final amountPaise = parseRupeesToPaise(_amountController.text);
    if (amountPaise == null || amountPaise <= 0) {
      setState(
        () => _errorMessage = 'Enter an installment amount greater than ₹0 with up to 2 decimals.',
      );
      return;
    }
    if (amountPaise > deposit.outstandingPaise) {
      setState(
        () => _errorMessage =
            'Installment cannot exceed the remaining deposit amount.',
      );
      return;
    }
    if (!RegExp(r'^\d{12}$').hasMatch(_utrController.text.trim())) {
      setState(
        () => _errorMessage = 'Enter the 12-digit UTR/reference number.',
      );
      return;
    }
    if (_proof == null ||
        _proof!.bytes.isEmpty ||
        _proof!.bytes.length > maxSecurityDepositProofBytes) {
      setState(() => _errorMessage = 'Choose a proof image up to 5 MB.');
      return;
    }
    final format = _formatFromName(_proof!.name);
    if (!const {'jpg', 'jpeg', 'png', 'webp'}.contains(format)) {
      setState(() => _errorMessage = 'Choose a JPG, PNG, or WebP image.');
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
      _idempotencyKey ??= _newIdempotencyKey();
    });
    var submissionPhase = 'preparing the upload';
    try {
      _permission ??= await widget.repository.prepareProofUpload(
        leaseId: widget.leaseId,
        idempotencyKey: _idempotencyKey!,
        format: format,
        bytes: _proof!.bytes.length,
      );
      if (!_proofUploaded) {
        try {
          submissionPhase = 'uploading the screenshot';
          await widget.repository.uploadProof(
            permission: _permission!,
            bytes: _proof!.bytes,
            format: format,
          );
          _proofUploaded = true;
        } catch (_) {
          _resetSubmission();
          rethrow;
        }
      }
      submissionPhase = 'submitting the proof';
      await widget.repository.submit(
        leaseId: widget.leaseId,
        uploadIntentId: _permission!.uploadIntentId,
        idempotencyKey: _idempotencyKey!,
        amountPaise: amountPaise,
        transactionRef: _utrController.text.trim(),
        paymentDate: _paymentDate.toIso8601String().substring(0, 10),
        note: _noteController.text.trim(),
        screenshotAmountPaise: _screenshotAmountPaise,
      );
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _proofSubmitted = true;
        _amountController.clear();
        _utrController.clear();
        _noteController.clear();
        _screenshotAmountPaise = null;
        _proof = null;
        _progress = 0;
        _resetSubmission();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Deposit proof submitted for landlord verification.'),
        ),
      );
    } catch (error) {
      debugPrint(
        'Security-deposit proof failed while $submissionPhase: $error',
      );
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _errorMessage = _submissionError(error, phase: submissionPhase);
      });
    }
  }

  String _submissionError(Object error, {String? phase}) {
    if (error is FirebaseFunctionsException) {
      return switch (error.code) {
        'unauthenticated' =>
          'Your session expired. Sign in again before submitting proof.',
        'permission-denied' =>
          'Only the tenant on this active lease can submit deposit proof.',
        'failed-precondition' =>
          error.message ?? 'This deposit is not currently accepting proof.',
        'already-exists' =>
          error.message ?? 'This UTR or submission key was already used.',
        'unavailable' || 'deadline-exceeded' =>
          phase == 'preparing the upload'
              ? 'Could not reach Firebase Functions to prepare the screenshot '
                    'upload. Check the phone-to-emulator connection, then retry.'
              : 'The submission result may be pending. Refresh the deposit '
                    'status before retrying.',
        _ =>
          error.message?.trim().isNotEmpty == true
              ? error.message!
              : 'Could not submit deposit proof. Check the details and retry.',
      };
    }
    if (error is FirebaseException) {
      return error.code == 'permission-denied'
          ? 'You are not authorized to view this deposit.'
          : 'Could not load deposit data. Check your connection and retry.';
    }
    if (error is StateError || error is FormatException) {
      return error.toString().replaceFirst('Bad state: ', '');
    }
    if (error is http.ClientException) {
      return 'Could not upload the screenshot: ${error.message}';
    }
    return 'Could not submit deposit proof. Check your connection and retry.';
  }

  String _statusLabel(String status) => switch (status) {
    'not_required' => 'No deposit required',
    'unpaid' => 'Awaiting payment',
    'partially_received' => 'Partially received',
    'pending_verification' => 'Proof awaiting verification',
    'received' => 'Received',
    _ => 'Status unavailable',
  };

  String _submittedLabel(DateTime date) {
    final local = date.toLocal();
    return '${local.year}-${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')} '
        '${local.hour.toString().padLeft(2, '0')}:'
        '${local.minute.toString().padLeft(2, '0')}';
  }

  String _paymentDateLabel() {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${_paymentDate.day.toString().padLeft(2, '0')} '
        '${months[_paymentDate.month - 1]} ${_paymentDate.year}';
  }

  Future<void> _selectPaymentDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _paymentDate,
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
    );
    if (selected == null || !mounted) return;
    setState(() => _paymentDate = selected);
  }

  Widget _buildSummary(SecurityDepositSummary deposit) {
    final propertyLabel = [
      deposit.propertyName,
      if (deposit.roomNumber.isNotEmpty) deposit.roomNumber,
    ].where((part) => part.isNotEmpty).join(' · ');
    return Column(
      key: const Key('tenant-security-deposit-summary'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: RentlyPalette.evergreenLight,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.circle, size: 8, color: RentlyPalette.evergreen),
                    const SizedBox(width: 8),
                    Text(
                      'SECURITY DEPOSIT',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: RentlyPalette.evergreen,
                        letterSpacing: 0.8,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const Spacer(),
            Flexible(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: RentlyPalette.warmSurface,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  _statusLabel(deposit.status),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          propertyLabel.isEmpty ? 'Your rental deposit' : propertyLabel,
          style: Theme.of(context).textTheme.titleLarge
              ?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.3),
        ),
        const SizedBox(height: 4),
        Text(
          'Required ${formatIndianRupeesFromPaise(deposit.amountRequiredPaise)}'
          '  ·  Received '
          '${formatIndianRupeesFromPaise(deposit.amountVerifiedPaise)}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  Future<void> _payDepositWithUpi({
    required String upiId,
    required SecurityDepositSummary deposit,
  }) async {
    if (deposit.pendingAttemptId != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('A deposit payment is already awaiting confirmation.'),
        ),
      );
      return;
    }
    final amountPaise = _paymentAmountPaise(deposit);
    if (amountPaise == null || amountPaise <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter a valid installment amount greater than ₹0.'),
        ),
      );
      return;
    }
    if (_amountController.text.trim().isEmpty) {
      _amountController.text = _securityDepositAmountInput(amountPaise);
    }
    if (amountPaise > deposit.outstandingPaise) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Installment cannot exceed the remaining deposit amount.',
          ),
        ),
      );
      return;
    }

    final messenger = ScaffoldMessenger.of(context);
    try {
      await widget.copyUpiId(upiId);
      if (!mounted) return;
      messenger.showSnackBar(const SnackBar(content: Text('UPI ID copied')));

      final apps = await widget.installedPaymentApps();
      if (!mounted) return;
      if (apps.isEmpty) {
        messenger.showSnackBar(
          const SnackBar(
            content: Text(
              'No supported payment app found. Scan the QR code or choose '
              'another payment app.',
            ),
          ),
        );
        return;
      }

      final selectedApp = await showPaymentAppPicker(context, apps: apps);
      if (!mounted || selectedApp == null) return;

      final launched = await widget.launchPaymentApp(selectedApp.packageName);
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            launched
                ? '${selectedApp.name} opened. Enter '
                      '${formatIndianRupeesFromPaise(amountPaise)} and paste '
                      'the copied UPI ID. Return here to upload proof.'
                : 'Could not open ${selectedApp.name}. Use the property QR '
                      'code or copy the UPI ID.',
          ),
        ),
      );
    } on PlatformException catch (error) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text('Could not open payment app: ${error.message}')),
      );
    } on MissingPluginException {
      if (!mounted) return;
      messenger.showSnackBar(
        const SnackBar(
          content: Text(
            'Payment app launching is unavailable. Use the property QR code '
            'or copy the UPI ID.',
          ),
        ),
      );
    }
  }

  Widget _buildAmountCard(SecurityDepositSummary deposit) {
    final amountPaise = _paymentAmountPaise(deposit);
    final colors = Theme.of(context).colorScheme;
    final amountLabel = amountPaise != null && amountPaise > 0
        ? formatIndianRupeesFromPaise(amountPaise)
        : 'Enter a valid amount';
    return Card(
      key: const Key('deposit-payment-amount-card'),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'AMOUNT TO PAY',
                    style: Theme.of(context).textTheme.labelSmall
                        ?.copyWith(letterSpacing: 0.8),
                  ),
                  const SizedBox(height: 6),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      amountLabel,
                      key: const Key('deposit-payment-amount'),
                      style: Theme.of(context).textTheme.headlineMedium
                          ?.copyWith(
                            color: amountPaise == null || amountPaise <= 0
                                ? colors.error
                                : colors.primary,
                            fontFamily: 'monospace',
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    'Remaining deposit: '
                    '${formatIndianRupeesFromPaise(deposit.outstandingPaise)}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              key: const Key('copy-deposit-payment-amount'),
              onPressed: amountPaise != null && amountPaise > 0
                  ? () => _copyPaymentValue(
                      _securityDepositAmountInput(amountPaise),
                      'Amount',
                    )
                  : null,
              style: OutlinedButton.styleFrom(
                shape: const StadiumBorder(),
                padding: const EdgeInsets.symmetric(horizontal: 14),
              ),
              icon: const Icon(Icons.content_copy, size: 17),
              label: const Text('Copy'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildUpiDetails(String propertyId, SecurityDepositSummary deposit) {
    return FutureBuilder(
      future: _propertyDetailsFor(propertyId),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Column(
            children: [
              _buildAmountCard(deposit),
              const SizedBox(height: 12),
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('Property UPI details could not be loaded.'),
                ),
              ),
            ],
          );
        }
        if (!snapshot.hasData) {
          return Column(
            children: [
              _buildAmountCard(deposit),
              const SizedBox(height: 20),
              const Center(child: CircularProgressIndicator()),
            ],
          );
        }
        final data = snapshot.data;
        final upiId = data?['upiId'] as String? ?? '';
        final payeeName = data?['upiDisplayName'] as String? ?? '';
        final qrImageUrl = data?['upiQrImageUrl'] as String? ?? '';
        final isConfigured = propertyUpiDetailsErrors(
          upiId: upiId,
          upiQrImageUrl: qrImageUrl,
          upiDisplayName: payeeName,
        ).isEmpty;
        if (!isConfigured) {
          return Column(
            children: [
              _buildAmountCard(deposit),
              const SizedBox(height: 12),
              const Card(
                key: Key('property-upi-not-configured'),
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'Landlord payment details are not available yet. Contact '
                    'your landlord before paying.',
                  ),
                ),
              ),
            ],
          );
        }
        final colors = Theme.of(context).colorScheme;
        return Column(
          children: [
            _buildAmountCard(deposit),
            const SizedBox(height: 12),
            Card(
              key: const Key('deposit-payment-details'),
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'PAY TO',
                      style: Theme.of(context).textTheme.labelSmall
                          ?.copyWith(letterSpacing: 0.8),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Payee name (as in UPI app)',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                payeeName,
                                key: const Key('deposit-payment-payee-name'),
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                            ],
                          ),
                        ),
                        Icon(
                          Icons.verified_user_outlined,
                          color: colors.tertiary,
                          size: 22,
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Divider(height: 1, color: colors.surfaceContainerHigh),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'UPI ID',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                              const SizedBox(height: 4),
                              SelectableText(
                                upiId,
                                key: const Key('deposit-payment-upi-id'),
                                style: Theme.of(context).textTheme.titleSmall
                                    ?.copyWith(fontFamily: 'monospace'),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          key: const Key('copy-deposit-upi-id'),
                          onPressed: () => _copyPaymentValue(upiId, 'UPI ID'),
                          style: OutlinedButton.styleFrom(
                            shape: const StadiumBorder(),
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                          ),
                          icon: const Icon(Icons.content_copy, size: 17),
                          label: const Text('Copy'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: RentlyPalette.warmNeutral,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Column(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: colors.surface,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: colors.outlineVariant),
                            ),
                            child: Image.network(
                              qrImageUrl,
                              key: const Key('deposit-payment-qr-image'),
                              width: 220,
                              height: 220,
                              fit: BoxFit.contain,
                              filterQuality: FilterQuality.medium,
                              errorBuilder: (_, _, _) => const SizedBox(
                                width: 220,
                                height: 220,
                                child: Center(
                                  child: Text(
                                    'Landlord QR image unavailable.',
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.qr_code_2,
                                color: colors.tertiary,
                                size: 18,
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  'Scan to pay with any UPI app',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Container(
              key: const Key('deposit-payment-instruction'),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: RentlyPalette.evergreenLight,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: RentlyPalette.evergreen.withValues(alpha: 0.15),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.info_outline,
                    color: RentlyPalette.evergreen,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Pay the exact amount, then come back and upload proof.',
                      style: Theme.of(context).textTheme.bodyMedium
                          ?.copyWith(color: RentlyPalette.evergreen),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildPayDock(SecurityDepositSummary deposit) {
    return FutureBuilder<Map<String, dynamic>?>(
      future: _propertyDetailsFor(deposit.propertyId),
      builder: (context, snapshot) {
        final data = snapshot.data;
        final upiId = data?['upiId'] as String? ?? '';
        final payeeName = data?['upiDisplayName'] as String? ?? '';
        final qrImageUrl = data?['upiQrImageUrl'] as String? ?? '';
        final isConfigured =
            snapshot.hasData &&
            propertyUpiDetailsErrors(
              upiId: upiId,
              upiQrImageUrl: qrImageUrl,
              upiDisplayName: payeeName,
            ).isEmpty;
        final amountPaise = _paymentAmountPaise(deposit);
        final isAmountValid =
            amountPaise != null &&
            amountPaise > 0 &&
            amountPaise <= deposit.outstandingPaise;
        final hasPendingAttempt = deposit.pendingAttemptId != null;
        final isEnabled =
            isConfigured &&
            isAmountValid &&
            !hasPendingAttempt &&
            deposit.outstandingPaise > 0;
        final buttonLabel = hasPendingAttempt
            ? 'Payment pending confirmation'
            : deposit.outstandingPaise <= 0
            ? 'Deposit paid'
            : snapshot.hasError
            ? 'Payment details unavailable'
            : 'Pay deposit';
        final colors = Theme.of(context).colorScheme;
        return SafeArea(
          top: false,
          child: Container(
            decoration: BoxDecoration(
              color: Theme.of(context).scaffoldBackgroundColor,
              border: Border(top: BorderSide(color: colors.outlineVariant)),
            ),
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 10),
            child: SizedBox(
              height: 52,
              child: FilledButton(
                key: const Key('pay-deposit-with-upi'),
                onPressed: isEnabled
                    ? () => _payDepositWithUpi(upiId: upiId, deposit: deposit)
                    : null,
                style: FilledButton.styleFrom(
                  shape: const StadiumBorder(),
                  backgroundColor: colors.primary,
                  foregroundColor: colors.onPrimary,
                  disabledBackgroundColor: colors.surfaceContainerHigh,
                ),
                child:
                    snapshot.connectionState == ConnectionState.waiting &&
                        !snapshot.hasData
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(buttonLabel),
              ),
            ),
          ),
        );
      },
    );
  }

  void _returnHome() {
    final callback = widget.onReturnHome;
    if (callback != null) {
      callback();
    } else if (Navigator.of(context).canPop()) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  Widget _buildReturnHomeButton() => FilledButton.icon(
    key: const Key('deposit-return-home'),
    onPressed: _returnHome,
    icon: const Icon(Icons.home_outlined),
    label: const Text('Back to home'),
  );

  Widget _buildCompletionCard(SecurityDepositSummary deposit) {
    final notRequired = deposit.status == 'not_required';
    return Card(
      key: const Key('deposit-payment-complete'),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Icon(
              notRequired ? Icons.info_outline : Icons.check_circle_outline,
              size: 42,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(height: 12),
            Text(
              notRequired
                  ? 'No deposit payment required'
                  : 'Security deposit fully received',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(
              notRequired
                  ? 'There is no security-deposit balance for this lease.'
                  : 'Your landlord has confirmed the full security deposit.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 18),
            _buildReturnHomeButton(),
          ],
        ),
      ),
    );
  }

  Widget _buildProofSubmittedCard() => Card(
    key: const Key('deposit-proof-submitted'),
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Icon(Icons.hourglass_top, size: 42),
          const SizedBox(height: 12),
          Text(
            'Deposit proof submitted',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          const Text(
            'Your landlord needs to verify this installment before it is '
            'added to the confirmed deposit balance.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 18),
          _buildReturnHomeButton(),
        ],
      ),
    ),
  );

  Future<void> _copyPaymentValue(String value, String label) async {
    try {
      await Clipboard.setData(ClipboardData(text: value));
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('$label copied')));
    } on PlatformException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not copy $label: ${error.message}')),
      );
    }
  }

  Widget _buildSubmissionForm(SecurityDepositSummary deposit) {
    if (deposit.amountRequiredPaise == 0 ||
        deposit.status == 'not_required' ||
        deposit.status == 'received') {
      return const SizedBox.shrink();
    }
    if (deposit.pendingAttemptId != null) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.info_outline, color: RentlyPalette.evergreen),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'A deposit installment is awaiting landlord verification. '
                  'You can submit another installment after it is reviewed.',
                ),
              ),
            ],
          ),
        ),
      );
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Submit an installment',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(
              'Pay using the property UPI details, then submit the actual amount '
              'and transaction proof. Only verified installments count as received.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const Key('deposit-payment-date'),
              onPressed: _isSubmitting ? null : _selectPaymentDate,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(50),
                backgroundColor: RentlyPalette.warmNeutral,
                side: const BorderSide(color: RentlyPalette.border),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: const Icon(Icons.calendar_today_outlined),
              label: Text('Payment date: ${_paymentDateLabel()}'),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('deposit-payment-note'),
              controller: _noteController,
              maxLength: 500,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Note (optional)',
                hintText: 'For example, paid in two parts',
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => _resetSubmission(),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('deposit-installment-amount'),
              controller: _amountController,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Installment amount (₹)',
                border: OutlineInputBorder(),
              ),
              onChanged: (_) {
                _resetSubmission();
                setState(() {});
              },
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('deposit-utr-reference'),
              controller: _utrController,
              readOnly: _isExtractingUtr,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              maxLength: 12,
              decoration: const InputDecoration(
                labelText: '12-digit UTR / transaction reference',
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => _resetSubmission(),
            ),
            if (_isExtractingUtr) ...[
              const SizedBox(height: 8),
              const Row(
                children: [
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Reading UTR on this device…',
                      key: Key('deposit-utr-ocr-loading'),
                    ),
                  ),
                ],
              ),
            ] else if (_utrOcrMessage != null) ...[
              const SizedBox(height: 8),
              Container(
                key: const Key('deposit-utr-ocr-status'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: RentlyPalette.evergreenLight,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _utrOcrMessage!,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: RentlyPalette.evergreen),
                ),
              ),
            ],
            if (_screenshotAmountPaise != null) ...[
              const SizedBox(height: 8),
              Builder(
                builder: (context) {
                  final amountPaise = parseRupeesToPaise(
                    _amountController.text,
                  );
                  if (amountPaise == null ||
                      amountPaise == _screenshotAmountPaise) {
                    return const SizedBox.shrink();
                  }
                  return Text(
                    'The screenshot shows '
                    '${formatIndianRupeesFromPaise(_screenshotAmountPaise!)} '
                    'but the installment is '
                    '${formatIndianRupeesFromPaise(amountPaise)}. Please check '
                    'both amounts before submitting.',
                    key: const Key('deposit-screenshot-amount-warning'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  );
                },
              ),
            ],
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const Key('pick-deposit-proof'),
              onPressed: _isSubmitting ? null : _selectProof,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
                backgroundColor: RentlyPalette.warmNeutral,
                side: const BorderSide(color: RentlyPalette.border),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: const Icon(Icons.image_outlined),
              label: Text(_proof?.name ?? 'Choose payment screenshot'),
            ),
            const SizedBox(height: 6),
            Text(
              'UTR reading happens on this device. The screenshot is uploaded '
              'only when you submit the proof.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (_proof != null) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: RentlyPalette.warmNeutral,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: RentlyPalette.border),
                ),
                child: Image.memory(
                  _proof!.bytes,
                  height: 180,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => const Text('Preview unavailable.'),
                ),
              ),
            ],
            if (_errorMessage != null) ...[
              const SizedBox(height: 8),
              Container(
                key: const Key('deposit-submission-error'),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _errorMessage!,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onErrorContainer,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 8),
            FilledButton.icon(
              key: const Key('submit-deposit-proof'),
              onPressed: _isSubmitting || _isExtractingUtr
                  ? null
                  : () => _submit(deposit),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
                backgroundColor: RentlyPalette.evergreen,
                foregroundColor: Colors.white,
                shape: const StadiumBorder(),
              ),
              icon: _isSubmitting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.upload_file),
              label: Text(
                _isSubmitting ? 'Submitting proof' : 'Submit installment proof',
              ),
            ),
            if (_isSubmitting) ...[
              const SizedBox(height: 8),
              LinearProgressIndicator(value: _progress == 0 ? null : _progress),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildAttempts() {
    return StreamBuilder<List<SecurityDepositAttempt>>(
      stream: _attemptsStream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_submissionError(snapshot.error!)),
              TextButton.icon(
                key: const Key('refresh-deposit-attempts'),
                onPressed: _refresh,
                icon: const Icon(Icons.refresh),
                label: const Text('Retry'),
              ),
            ],
          );
        }
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final attempts = snapshot.data ?? const <SecurityDepositAttempt>[];
        if (attempts.isEmpty) {
          return const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text('No deposit installments submitted yet.'),
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Installment history',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            for (final attempt in attempts)
              Card(
                key: Key('deposit-attempt-${attempt.id}'),
                child: ListTile(
                  title: Text(formatIndianRupeesFromPaise(attempt.amountPaise)),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('UTR: ${attempt.transactionRef}'),
                      Text(
                        'Submitted: ${_submittedLabel(attempt.submittedAt)}',
                      ),
                      Text('Status: ${_statusLabel(attempt.status)}'),
                      if (attempt.rejectionReason != null)
                        Text('Reason: ${attempt.rejectionReason}'),
                    ],
                  ),
                  isThreeLine: true,
                  trailing: IconButton(
                    tooltip: 'View proof',
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (context) => Dialog(
                        child: InteractiveViewer(
                          child: Image.network(
                            attempt.proofUrl,
                            errorBuilder: (_, _, _) => const Padding(
                              padding: EdgeInsets.all(24),
                              child: Text('Proof image could not be loaded.'),
                            ),
                          ),
                        ),
                      ),
                    ),
                    icon: const Icon(Icons.image_outlined),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: RentlyTheme.light,
      child: StreamBuilder<SecurityDepositSummary?>(
        stream: _depositStream,
        builder: (context, snapshot) {
          final deposit = snapshot.data;
          if (widget.openProofUploadOnStart &&
              !_initialProofUploadRequested &&
              deposit != null) {
            _initialProofUploadRequested = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) unawaited(_selectProof());
            });
          }
          return Scaffold(
            appBar: AppBar(
              title: const Text('Pay deposit'),
              actions: [
                Padding(
                  padding: const EdgeInsets.only(right: 16),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      child: Text(
                        'Rently',
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(
                              color: Theme.of(context)
                                  .colorScheme
                                  .onPrimaryContainer,
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            body: snapshot.hasError
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_submissionError(snapshot.error!)),
                        TextButton.icon(
                          key: const Key('refresh-security-deposit'),
                          onPressed: _refresh,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Retry'),
                        ),
                      ],
                    ),
                  )
                : snapshot.connectionState == ConnectionState.waiting &&
                      !snapshot.hasData
                ? const Center(child: CircularProgressIndicator())
                : deposit == null
                ? const Center(
                    child: Text(
                      'No security-deposit requirement exists for this lease.',
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
                    children: [
                      _buildSummary(deposit),
                      if (deposit.outstandingPaise <= 0) ...[
                        const SizedBox(height: 18),
                        _buildCompletionCard(deposit),
                      ] else if (_proofSubmitted) ...[
                        const SizedBox(height: 18),
                        _buildProofSubmittedCard(),
                      ] else ...[
                        const SizedBox(height: 18),
                        _buildUpiDetails(deposit.propertyId, deposit),
                        const SizedBox(height: 20),
                        _buildSubmissionForm(deposit),
                        const SizedBox(height: 20),
                        _buildAttempts(),
                      ],
                    ],
                  ),
            bottomNavigationBar:
                deposit == null ||
                    deposit.outstandingPaise <= 0 ||
                    _proofSubmitted
                ? null
                : _buildPayDock(deposit),
          );
        },
      ),
    );
  }
}
