import 'dart:async';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../design_system/rently_theme.dart';
import '../../services/payment_app_launcher.dart';
import '../../services/property_payment_details.dart';
import '../../design_system/rently_currency.dart';
import '../../services/security_deposit_utr_ocr.dart';
import '../../services/tenant_billing_repository.dart';
import '../../services/tenant_payment_submission_service.dart';
import '../../widgets/payment_app_picker.dart';

class PickedRentPaymentProof {
  const PickedRentPaymentProof({
    required this.name,
    required this.bytes,
    this.path,
  });

  final String name;
  final Uint8List bytes;
  final String? path;
}

typedef RentPaymentProofPicker = Future<PickedRentPaymentProof?> Function();
typedef RentPaymentProofOcr = Future<PaymentProofOcrResult> Function(
  String imagePath,
);

class TenantRentPaymentScreen extends StatefulWidget {
  const TenantRentPaymentScreen({
    required this.bill,
    this.submissionService,
    this.installedPaymentApps,
    this.launchPaymentApp,
    this.copyUpiId,
    this.pickProof,
    this.extractPaymentProof,
    this.onReturnHome,
    this.openProofUploadOnStart = false,
    super.key,
  });

  final TenantRentBill bill;
  final TenantPaymentSubmissionService? submissionService;
  final InstalledPaymentAppsLoader? installedPaymentApps;
  final PaymentAppOpener? launchPaymentApp;
  final PaymentIdCopier? copyUpiId;
  final RentPaymentProofPicker? pickProof;
  final RentPaymentProofOcr? extractPaymentProof;
  final VoidCallback? onReturnHome;
  final bool openProofUploadOnStart;

  @override
  State<TenantRentPaymentScreen> createState() =>
      _TenantRentPaymentScreenState();
}

class _TenantRentPaymentScreenState extends State<TenantRentPaymentScreen>
    with WidgetsBindingObserver {
  late final TenantPaymentSubmissionService _service =
      widget.submissionService ?? FirebaseTenantPaymentSubmissionService();
  late Stream<PropertyPaymentDetails?> _paymentDetails;
  bool _launchAttempted = false;
  bool _leftAppForPayment = false;
  bool _showingReturnDialog = false;
  bool _initialProofUploadRequested = false;
  PropertyPaymentDetails? _latestPaymentDetails;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _watchPaymentDetails();
  }

  void _watchPaymentDetails() {
    final propertyId = widget.bill.propertyId;
    if (propertyId == null || propertyId.trim().isEmpty) {
      _paymentDetails = Stream<PropertyPaymentDetails?>.error(
        const FormatException('This bill is missing its property.'),
      );
      return;
    }
    _paymentDetails = _service.watchPropertyPaymentDetails(propertyId);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      if (_launchAttempted) _leftAppForPayment = true;
      return;
    }
    if (state == AppLifecycleState.resumed &&
        _launchAttempted &&
        _leftAppForPayment) {
      _launchAttempted = false;
      _leftAppForPayment = false;
      unawaited(_askWhetherPaymentWasCompleted());
    }
  }

  String _amountText() =>
      formatIndianRupeesFromPaise(widget.bill.total).replaceFirst('₹', '');

  String _paymentPeriod() {
    final parts = widget.bill.billingMonth.split('-');
    final year = parts.first;
    final month = parts.length == 2 ? int.tryParse(parts.last) : null;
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
    if (month == null || month < 1 || month > months.length) {
      return widget.bill.billingMonth;
    }
    return '${months[month - 1]} $year';
  }

  Future<void> _launchPaymentApp(String upiId) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await (widget.copyUpiId ?? PaymentAppLauncher.copyUpiId)(upiId);
      if (!mounted) return;
      messenger.showSnackBar(const SnackBar(content: Text('UPI ID copied')));

      final apps =
          await (widget.installedPaymentApps ??
              PaymentAppLauncher.getInstalledApps)();
      if (!mounted) return;
      if (apps.isEmpty) {
        messenger.showSnackBar(
          const SnackBar(
            content: Text(
              'No supported payment app is installed. Scan the landlord QR '
              'or choose another UPI app.',
            ),
          ),
        );
        return;
      }

      final selectedApp = await showPaymentAppPicker(context, apps: apps);
      if (!mounted || selectedApp == null) return;

      setState(() {
        _launchAttempted = true;
        _leftAppForPayment = false;
      });
      final launched =
          await (widget.launchPaymentApp ?? PaymentAppLauncher.openApp)(
            selectedApp.packageName,
          );
      if (!mounted) return;
      if (!launched) {
        _launchAttempted = false;
        messenger.showSnackBar(
          SnackBar(content: Text('Could not open ${selectedApp.name}.')),
        );
      }
    } on MissingPluginException {
      if (!mounted) return;
      _launchAttempted = false;
      messenger.showSnackBar(
        const SnackBar(
          content: Text(
            'Payment app launching is unavailable. Scan the QR or use another '
            'UPI app.',
          ),
        ),
      );
    } on PlatformException catch (error) {
      if (!mounted) return;
      _launchAttempted = false;
      messenger.showSnackBar(
        SnackBar(
          content: Text('Could not open a payment app: ${error.message}'),
        ),
      );
    }
  }

  Future<void> _copyUpiId(String upiId) async {
    try {
      await (widget.copyUpiId ?? PaymentAppLauncher.copyUpiId)(upiId);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('UPI ID copied')));
    } on PlatformException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not copy the UPI ID: ${error.message}')),
      );
    }
  }

  Future<void> _copyAmount() async {
    try {
      await Clipboard.setData(ClipboardData(text: _amountText()));
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Amount copied')));
    } on PlatformException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not copy the amount: ${error.message}')),
      );
    }
  }

  Future<void> _askWhetherPaymentWasCompleted() async {
    if (!mounted || _showingReturnDialog) return;
    _showingReturnDialog = true;
    try {
      final uploadProof = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Did you complete the payment?'),
          content: const Text(
            'Opening a UPI app does not confirm that a payment was made.',
          ),
          actions: [
            TextButton(
              key: const Key('upi-payment-not-yet'),
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Not yet'),
            ),
            FilledButton(
              key: const Key('upi-payment-upload-proof'),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Upload proof'),
            ),
          ],
        ),
      );
      if (!mounted || uploadProof != true) return;
      await _openProofUpload();
    } finally {
      _showingReturnDialog = false;
    }
  }

  Future<void> _openProofUpload() async {
    final details = _latestPaymentDetails;
    if (!mounted || details == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => TenantRentProofUploadScreen(
          bill: widget.bill,
          paymentDetails: details,
          service: _service,
          pickProof: widget.pickProof ?? _pickRentProofFromGallery,
          extractPaymentProof:
              widget.extractPaymentProof ??
              SecurityDepositUtrOcr().recognizePaymentProof,
          onReturnHome: widget.onReturnHome,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Pay rent')),
      body: StreamBuilder<PropertyPaymentDetails?>(
        stream: _paymentDetails,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return _PaymentProfileError(
              message:
                  'Could not load landlord payment details. Check your '
                  'connection and try again.',
              onRetry: () => setState(_watchPaymentDetails),
            );
          }
          if (snapshot.connectionState == ConnectionState.waiting &&
              !snapshot.hasData) {
            return const Center(
              child: CircularProgressIndicator(key: Key('upi-profile-loading')),
            );
          }
          final details = snapshot.data;
          if (widget.openProofUploadOnStart &&
              !_initialProofUploadRequested &&
              details != null) {
            _initialProofUploadRequested = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) unawaited(_openProofUpload());
            });
          }
          return _buildPaymentContent(details);
        },
      ),
    );
  }

  Widget _buildPaymentContent(PropertyPaymentDetails? details) {
    _latestPaymentDetails = details;
    final configured = details != null;
    final amount = _amountText();
    final payeeName = configured ? details.upiDisplayName : 'Not available';
    final upiId = configured ? details.upiId : 'Not available';

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 120),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Chip(
              key: const Key('rent-payment-period'),
              label: Text('Rent · ${_paymentPeriod()}'),
            ),
            Text('Due ${widget.bill.dueDate}'),
          ],
        ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Total rent payable'),
                      const SizedBox(height: 4),
                      Text(
                        '₹$amount',
                        key: const Key('upi-rent-amount'),
                        style: Theme.of(context).textTheme.headlineMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                ),
                OutlinedButton.icon(
                  key: const Key('copy-upi-amount'),
                  onPressed: _copyAmount,
                  icon: const Icon(Icons.copy),
                  label: const Text('Copy'),
                ),
              ],
            ),
          ),
        ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Payee name (as in UPI app)'),
                const SizedBox(height: 4),
                Text(
                  payeeName,
                  key: const Key('upi-payee-name'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const Divider(height: 24),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('UPI ID'),
                          const SizedBox(height: 4),
                          SelectableText(upiId, key: const Key('upi-payee-id')),
                        ],
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const Key('copy-upi-id'),
                      onPressed: configured
                          ? () => _copyUpiId(details.upiId)
                          : null,
                      icon: const Icon(Icons.copy),
                      label: const Text('Copy'),
                    ),
                  ],
                ),
                if (configured) ...[
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Column(
                      children: [
                        Image.network(
                          details.upiQrImageUrl,
                          key: const Key('landlord-payment-qr-image'),
                          width: 220,
                          height: 220,
                          fit: BoxFit.contain,
                          errorBuilder: (context, error, stackTrace) =>
                              const SizedBox(
                                height: 220,
                                child: Center(
                                  child: Text('Landlord QR image unavailable.'),
                                ),
                              ),
                        ),
                        const SizedBox(height: 8),
                        const Text('Scan with any UPI app'),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (!configured)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                "Landlord hasn't added payment details yet",
                key: Key('landlord-payment-details-missing'),
                textAlign: TextAlign.center,
              ),
            ),
          ),
        const Card(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: Text(
              'Pay the exact amount, then come back and upload proof.',
              key: Key('rent-payment-instruction'),
            ),
          ),
        ),
        FilledButton(
          key: const Key('pay-with-upi-app'),
          onPressed: configured ? () => _launchPaymentApp(details.upiId) : null,
          child: const Text('Pay'),
        ),
        OutlinedButton(
          key: const Key('upload-rent-payment-proof'),
          onPressed: configured ? _openProofUpload : null,
          child: const Text("I've paid — upload proof"),
        ),
      ],
    );
  }
}

Future<PickedRentPaymentProof?> _pickRentProofFromGallery() async {
  final image = await ImagePicker().pickImage(source: ImageSource.gallery);
  if (image == null) return null;
  return PickedRentPaymentProof(
    name: image.name,
    bytes: await image.readAsBytes(),
    path: image.path,
  );
}

class TenantRentProofUploadScreen extends StatefulWidget {
  const TenantRentProofUploadScreen({
    required this.bill,
    required this.paymentDetails,
    required this.service,
    required this.pickProof,
    required this.extractPaymentProof,
    this.onReturnHome,
    super.key,
  });

  final TenantRentBill bill;
  final PropertyPaymentDetails paymentDetails;
  final TenantPaymentSubmissionService service;
  final RentPaymentProofPicker pickProof;
  final RentPaymentProofOcr extractPaymentProof;
  final VoidCallback? onReturnHome;

  @override
  State<TenantRentProofUploadScreen> createState() =>
      _TenantRentProofUploadScreenState();
}

class _TenantRentProofUploadScreenState
    extends State<TenantRentProofUploadScreen> {
  final _utrController = TextEditingController();
  final _noteController = TextEditingController();
  PickedRentPaymentProof? _proof;
  DateTime _paymentDate = DateTime.now();
  PaymentProofOcrResult? _ocrResult;
  String? _ocrMessage;
  String? _errorMessage;
  PreparedPaymentProofUpload? _permission;
  String? _idempotencyKey;
  bool _isExtracting = false;
  bool _isSubmitting = false;
  bool _proofUploaded = false;
  bool _proofSubmitted = false;
  double _progress = 0;
  int _ocrRequest = 0;

  @override
  void dispose() {
    _utrController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  String _dateString(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  String _dateLabel(DateTime date) =>
      '${date.day.toString().padLeft(2, '0')}/'
      '${date.month.toString().padLeft(2, '0')}/${date.year}';

  void _resetSubmission() {
    _permission = null;
    _idempotencyKey = null;
    _proofUploaded = false;
    _progress = 0;
  }

  Future<void> _selectPaymentDate() async {
    final now = DateTime.now();
    final selected = await showDatePicker(
      context: context,
      initialDate: _paymentDate.isAfter(now) ? now : _paymentDate,
      firstDate: DateTime(2000),
      lastDate: now,
    );
    if (selected == null || !mounted) return;
    setState(() {
      _paymentDate = selected;
      _resetSubmission();
    });
  }

  Future<void> _selectProof() async {
    final picked = await widget.pickProof();
    if (!mounted || picked == null) return;
    final request = ++_ocrRequest;
    setState(() {
      _proof = picked;
      _utrController.clear();
      _ocrResult = null;
      _errorMessage = null;
      _ocrMessage = null;
      _isExtracting = picked.path?.isNotEmpty == true;
      _resetSubmission();
    });
    final path = picked.path;
    if (path == null || path.isEmpty) {
      setState(() {
        _isExtracting = false;
        _ocrMessage = "We couldn't read the UTR, please enter it.";
      });
      return;
    }
    try {
      final result = await widget.extractPaymentProof(path);
      if (!mounted || request != _ocrRequest) return;
      setState(() {
        _ocrResult = result;
        _isExtracting = false;
        if (result.transactionRef != null &&
            RegExp(r'^\d{12}$').hasMatch(result.transactionRef!)) {
          _utrController.text = result.transactionRef!;
          _ocrMessage = 'UTR detected. Check it before submitting.';
        } else {
          _ocrMessage = "We couldn't read the UTR, please enter it.";
        }
      });
    } on Exception catch (error, stackTrace) {
      debugPrint('On-device payment proof recognition failed: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (!mounted || request != _ocrRequest) return;
      setState(() {
        _isExtracting = false;
        _ocrMessage = "We couldn't read the UTR, please enter it.";
      });
    }
  }

  Future<void> _submit() async {
    if (_isSubmitting) return;
    if (_isExtracting) {
      setState(() => _errorMessage = 'Wait for screenshot reading to finish.');
      return;
    }
    if (_proof == null || _proof!.bytes.isEmpty) {
      setState(() => _errorMessage = 'Choose a payment screenshot first.');
      return;
    }
    if (_proof!.bytes.length > maxPaymentProofBytes) {
      setState(() => _errorMessage = 'Choose an image no larger than 5 MB.');
      return;
    }
    final transactionRef = _utrController.text.trim();
    if (!RegExp(r'^\d{12}$').hasMatch(transactionRef)) {
      setState(
        () => _errorMessage = 'Enter the 12-digit UTR/reference number.',
      );
      return;
    }
    final format = detectPaymentProofFormat(_proof!.bytes);
    if (format == null) {
      setState(() => _errorMessage = 'Choose a valid JPG, PNG, or WebP image.');
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
      _idempotencyKey ??= createPaymentUploadIdempotencyKey();
    });

    try {
      _permission ??= await widget.service.prepareProofUpload(
        rentChargeId: widget.bill.id,
        idempotencyKey: _idempotencyKey!,
        format: format,
        bytes: _proof!.bytes.length,
      );
      if (!_proofUploaded) {
        await widget.service.uploadProof(
          permission: _permission!,
          bytes: _proof!.bytes,
          format: format,
          onProgress: (sent, total) {
            if (!mounted || total <= 0) return;
            setState(() => _progress = sent / total);
          },
        );
        _proofUploaded = true;
      }
      final tenantId = widget.service.authenticatedTenantId;
      await widget.service.saveSubmissionAttempt(
        expectedTenantId: tenantId,
        rentChargeId: widget.bill.id,
        uploadIntentId: _permission!.uploadIntentId,
        transactionRef: transactionRef,
        paymentDate: _dateString(_paymentDate),
        note: _noteController.text.trim(),
        screenshotAmountPaise: _ocrResult?.amountPaise,
        idempotencyKey: _idempotencyKey!,
        state: PaymentSubmissionAttemptState.submitting,
      );
      await widget.service.submitPayment(
        expectedTenantId: tenantId,
        rentChargeId: widget.bill.id,
        uploadIntentId: _permission!.uploadIntentId,
        transactionRef: transactionRef,
        paymentDate: _dateString(_paymentDate),
        note: _noteController.text.trim(),
        screenshotAmountPaise: _ocrResult?.amountPaise,
        idempotencyKey: _idempotencyKey!,
      );
      await widget.service.clearSubmissionAttempt(
        expectedTenantId: tenantId,
        rentChargeId: widget.bill.id,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Payment pending confirmation')),
      );
      setState(() {
        _isSubmitting = false;
        _proofSubmitted = true;
      });
    } on PaymentUploadException catch (error) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _errorMessage = error.message;
      });
    } on PaymentSubmissionException catch (error) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _errorMessage = error.message;
      });
    } on FirebaseFunctionsException catch (error) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _errorMessage = error.message ?? 'Could not submit payment proof.';
      });
    } on Exception catch (error, stackTrace) {
      debugPrint('Rent payment proof submission failed: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _errorMessage = 'Could not submit payment proof. Please retry.';
      });
    }
  }

  Widget _buildAmountWarning() {
    final screenshotAmount = _ocrResult?.amountPaise;
    if (screenshotAmount == null || screenshotAmount == widget.bill.total) {
      return const SizedBox.shrink();
    }
    return Text(
      'The screenshot shows '
      '${formatIndianRupeesFromPaise(screenshotAmount)} but the bill is '
      '${formatIndianRupeesFromPaise(widget.bill.total)}. Please check both '
      'amounts before submitting.',
      key: const Key('rent-screenshot-amount-warning'),
      style: TextStyle(color: Theme.of(context).colorScheme.error),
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

  Widget _buildSubmittedCard() => Card(
    key: const Key('rent-proof-submitted'),
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Icon(Icons.hourglass_top, size: 42),
          const SizedBox(height: 12),
          Text(
            'Rent proof submitted',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          const Text(
            'Your payment is pending landlord confirmation. It will be marked '
            'as paid after your landlord verifies it.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 18),
          FilledButton.icon(
            key: const Key('rent-return-home'),
            onPressed: _returnHome,
            icon: const Icon(Icons.home_outlined),
            label: const Text('Back to home'),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (_proofSubmitted) {
      return Scaffold(
        appBar: AppBar(title: const Text('Payment proof')),
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: _buildSubmittedCard(),
          ),
        ),
      );
    }
    final amount = formatIndianRupeesFromPaise(widget.bill.total);
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: RentlyPalette.warmNeutral,
        title: const Text('Payment proof'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: RentlyPalette.evergreenLight,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                child: Text(
                  'Rently',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: RentlyPalette.evergreen,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
        children: [
          Container(
            key: const Key('rent-proof-summary'),
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: RentlyPalette.warmSurface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: RentlyPalette.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: RentlyPalette.evergreenLight,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: RentlyPalette.evergreen.withValues(alpha: 0.15),
                    ),
                  ),
                  child: Text(
                    'RENT · ${_formatPaymentMonth(widget.bill.billingMonth)}',
                    key: const Key('rent-proof-period'),
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: RentlyPalette.evergreen,
                      letterSpacing: 0.6,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(height: 22),
                Text(
                  'Payment amount',
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(color: RentlyPalette.muted),
                ),
                const SizedBox(height: 4),
                Text(
                  amount,
                  key: const Key('rent-proof-amount'),
                  style: Theme.of(context).textTheme.headlineLarge?.copyWith(
                    color: RentlyPalette.evergreen,
                    fontWeight: FontWeight.w700,
                    fontFamily: 'monospace',
                    letterSpacing: -0.7,
                  ),
                ),
                const SizedBox(height: 18),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: RentlyPalette.warmNeutral,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: RentlyPalette.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'PAID TO',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: RentlyPalette.evergreen,
                          letterSpacing: 0.8,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        widget.paymentDetails.upiDisplayName,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(color: RentlyPalette.text),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        widget.paymentDetails.upiId,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: RentlyPalette.muted,
                          fontFamily: 'monospace',
                        ),
                      ),
                      const SizedBox(height: 12),
                      Center(
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: RentlyPalette.warmSurface,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: RentlyPalette.border),
                          ),
                          child: Image.network(
                            widget.paymentDetails.upiQrImageUrl,
                            key: const Key('rent-proof-qr-image'),
                            width: 176,
                            height: 176,
                            fit: BoxFit.contain,
                            errorBuilder: (_, _, _) => const SizedBox(
                              width: 176,
                              height: 120,
                              child: Center(
                                child: Text('Landlord QR image unavailable.'),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Center(
                        child: Text(
                          'Scan to pay with any UPI app',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Container(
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
                  Icons.shield_outlined,
                  color: RentlyPalette.evergreen,
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Add your payment screenshot and UTR. Your screenshot is '
                    'uploaded securely only when you submit.',
                    style: Theme.of(context).textTheme.bodyMedium
                        ?.copyWith(color: RentlyPalette.evergreen),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Card(
            key: const Key('rent-proof-submission-form'),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Submit payment proof',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Your payment will be pending landlord confirmation.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 14),
                  OutlinedButton.icon(
                    key: const Key('rent-payment-date'),
                    onPressed: _isSubmitting ? null : _selectPaymentDate,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(50),
                      backgroundColor: RentlyPalette.warmNeutral,
                      side: const BorderSide(color: RentlyPalette.border),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(
                      Icons.calendar_month_outlined,
                      color: RentlyPalette.muted,
                    ),
                    label: Text('Payment date: ${_dateLabel(_paymentDate)}'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const Key('rent-payment-note'),
                    controller: _noteController,
                    maxLength: 500,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Note (optional)',
                      hintText: 'For example, paid in two parts',
                      border: OutlineInputBorder(),
                      counterText: '',
                    ),
                    onChanged: (_) => _resetSubmission(),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const Key('rent-utr-reference'),
                    controller: _utrController,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    maxLength: 12,
                    decoration: const InputDecoration(
                      labelText: '12-digit UTR',
                      hintText: 'UPI transaction reference',
                      border: OutlineInputBorder(),
                      counterText: '',
                    ),
                    onChanged: (_) => _resetSubmission(),
                  ),
                  if (_isExtracting)
                    const Padding(
                      padding: EdgeInsets.only(top: 10),
                      child: LinearProgressIndicator(
                        key: Key('rent-utr-ocr-loading'),
                        color: RentlyPalette.evergreen,
                        backgroundColor: RentlyPalette.evergreenLight,
                        borderRadius: BorderRadius.all(Radius.circular(99)),
                      ),
                    )
                  else if (_ocrMessage != null) ...[
                    const SizedBox(height: 8),
                    Container(
                      key: const Key('rent-utr-ocr-status'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: RentlyPalette.evergreenLight,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            _utrController.text.isEmpty
                                ? Icons.info_outline
                                : Icons.check_circle_outline,
                            size: 18,
                            color: RentlyPalette.evergreen,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _ocrMessage!,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: RentlyPalette.evergreen),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (_proof != null) ...[
                    const SizedBox(height: 12),
                    _buildAmountWarning(),
                  ],
                  const SizedBox(height: 14),
                  OutlinedButton.icon(
                    key: const Key('pick-rent-payment-proof'),
                    onPressed: _isSubmitting ? null : _selectProof,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                      backgroundColor: RentlyPalette.warmNeutral,
                      side: const BorderSide(color: RentlyPalette.border),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: Icon(
                      _proof == null
                          ? Icons.image_outlined
                          : Icons.check_circle_outline,
                      color: RentlyPalette.evergreen,
                    ),
                    label: Text(
                      _proof?.name ?? 'Choose payment screenshot',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'UTR reading happens on this device. The screenshot is '
                    'uploaded only when you submit the proof.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (_proof != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: RentlyPalette.warmNeutral,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: RentlyPalette.border),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Image.memory(
                          _proof!.bytes,
                          height: 190,
                          fit: BoxFit.contain,
                          errorBuilder: (_, _, _) => const SizedBox(
                            height: 120,
                            child: Center(child: Text('Preview unavailable.')),
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (_errorMessage != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      key: const Key('rent-proof-error'),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: colors.errorContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        _errorMessage!,
                        style: Theme.of(context).textTheme.bodyMedium
                            ?.copyWith(color: colors.onErrorContainer),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Container(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 10),
          decoration: BoxDecoration(
            color: colors.surface,
            border: Border(top: BorderSide(color: colors.outlineVariant)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: double.infinity,
                height: 54,
                child: FilledButton.icon(
                  key: const Key('submit-rent-payment-proof'),
                  onPressed: _isSubmitting || _isExtracting ? null : _submit,
                  style: FilledButton.styleFrom(
                    backgroundColor: RentlyPalette.evergreen,
                    foregroundColor: Colors.white,
                    shape: const StadiumBorder(),
                  ),
                  icon: _isSubmitting
                      ? const SizedBox(
                          height: 19,
                          width: 19,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.lock_outline),
                  label: Text(
                    _isSubmitting ? 'Submitting proof' : 'Submit proof',
                  ),
                ),
              ),
              if (_isSubmitting) ...[
                const SizedBox(height: 9),
                LinearProgressIndicator(
                  value: _progress == 0 ? null : _progress,
                  borderRadius: const BorderRadius.all(Radius.circular(99)),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _PaymentProfileError extends StatelessWidget {
  const _PaymentProfileError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(message, textAlign: TextAlign.center),
          const SizedBox(height: 12),
          OutlinedButton(
            key: const Key('retry-upi-profile'),
            onPressed: onRetry,
            child: const Text('Retry'),
          ),
        ],
      ),
    ),
  );
}

String _formatPaymentMonth(String billingMonth) {
  final parts = billingMonth.split('-');
  final year = parts.first;
  final month = parts.length == 2 ? int.tryParse(parts.last) : null;
  const months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];
  if (month == null || month < 1 || month > months.length) {
    return billingMonth;
  }
  return '${months[month - 1]} $year';
}
