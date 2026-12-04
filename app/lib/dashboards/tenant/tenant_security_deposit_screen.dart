import 'dart:math';
import 'dart:typed_data';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../design_system/rently_currency.dart';
import '../../services/monthly_billing_repository.dart';
import '../../services/property_service.dart';
import '../../services/security_deposit_repository.dart';
import '../../widgets/property_upi_payment_info_card.dart';

class PickedSecurityDepositProof {
  const PickedSecurityDepositProof({required this.name, required this.bytes});

  final String name;
  final Uint8List bytes;
}

typedef SecurityDepositProofPicker =
    Future<PickedSecurityDepositProof?> Function();
typedef SecurityDepositPropertyDetailsLoader =
    Future<Map<String, dynamic>?> Function(String propertyId);

class TenantSecurityDepositScreen extends StatefulWidget {
  const TenantSecurityDepositScreen({
    required this.leaseId,
    this.repository,
    this.pickProof,
    this.loadPropertyDetails,
    super.key,
  });

  final String leaseId;
  final SecurityDepositRepository? repository;
  final SecurityDepositProofPicker? pickProof;
  final SecurityDepositPropertyDetailsLoader? loadPropertyDetails;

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
          repository: _repository,
          pickProof: widget.pickProof ?? _pickProofFromGallery,
          loadPropertyDetails:
              widget.loadPropertyDetails ?? _loadPropertyDetails,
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
  );
}

Future<Map<String, dynamic>?> _loadPropertyDetails(String propertyId) async {
  final snapshot = await PropertyService().getProperty(propertyId);
  return snapshot.data();
}

class _TenantSecurityDepositContent extends StatefulWidget {
  const _TenantSecurityDepositContent({
    required this.leaseId,
    required this.repository,
    required this.pickProof,
    required this.loadPropertyDetails,
    super.key,
  });

  final String leaseId;
  final SecurityDepositRepository repository;
  final SecurityDepositProofPicker pickProof;
  final SecurityDepositPropertyDetailsLoader loadPropertyDetails;

  @override
  State<_TenantSecurityDepositContent> createState() =>
      _TenantSecurityDepositContentState();
}

class _TenantSecurityDepositContentState
    extends State<_TenantSecurityDepositContent> {
  final _amountController = TextEditingController();
  final _utrController = TextEditingController();
  late Stream<SecurityDepositSummary?> _depositStream;
  late Stream<List<SecurityDepositAttempt>> _attemptsStream;
  PickedSecurityDepositProof? _proof;
  PreparedSecurityDepositUpload? _permission;
  String? _idempotencyKey;
  String? _errorMessage;
  bool _recipientConfirmed = false;
  bool _proofUploaded = false;
  bool _isSubmitting = false;
  double _progress = 0;
  final Map<String, Future<Map<String, dynamic>?>> _propertyDetails = {};

  @override
  void initState() {
    super.initState();
    _watchData();
  }

  @override
  void dispose() {
    _amountController.dispose();
    _utrController.dispose();
    super.dispose();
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
    setState(() {
      _proof = picked;
      _errorMessage = null;
      _resetSubmission();
    });
  }

  Future<void> _submit(SecurityDepositSummary deposit) async {
    if (_isSubmitting) return;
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
    if (!RegExp(r'^[A-Za-z0-9]{6,30}$').hasMatch(_utrController.text.trim())) {
      setState(
        () => _errorMessage =
            'Enter a 6-30 character alphanumeric UTR/reference.',
      );
      return;
    }
    if (_proof == null ||
        _proof!.bytes.isEmpty ||
        _proof!.bytes.length > maxSecurityDepositProofBytes) {
      setState(() => _errorMessage = 'Choose a proof image up to 5 MB.');
      return;
    }
    if (!_recipientConfirmed) {
      setState(
        () => _errorMessage =
            'Confirm the UPI recipient before submitting proof.',
      );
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
    try {
      _permission ??= await widget.repository.prepareProofUpload(
        leaseId: widget.leaseId,
        idempotencyKey: _idempotencyKey!,
        format: format,
        bytes: _proof!.bytes.length,
      );
      if (!_proofUploaded) {
        try {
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
      await widget.repository.submit(
        leaseId: widget.leaseId,
        uploadIntentId: _permission!.uploadIntentId,
        idempotencyKey: _idempotencyKey!,
        amountPaise: amountPaise,
        transactionRef: _utrController.text.trim(),
      );
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _amountController.clear();
        _utrController.clear();
        _proof = null;
        _recipientConfirmed = false;
        _progress = 0;
        _resetSubmission();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Deposit proof submitted for landlord verification.'),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _errorMessage = _submissionError(error);
      });
    }
  }

  String _submissionError(Object error) {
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
        'unavailable' || 'deadline-exceeded' => 'The result may be pending. Refresh the deposit status before retrying.',
        _ => 'Could not submit deposit proof. Check the details and retry.',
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

  Widget _buildSummary(SecurityDepositSummary deposit) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      key: const Key('tenant-security-deposit-summary'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Security deposit',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              'Required: ${formatIndianRupeesFromPaise(deposit.amountRequiredPaise)}',
            ),
            Text(
              'Verified: ${formatIndianRupeesFromPaise(deposit.amountVerifiedPaise)}',
            ),
            Text(
              'Remaining: ${formatIndianRupeesFromPaise(deposit.outstandingPaise)}',
            ),
            const SizedBox(height: 8),
            Chip(
              avatar: Icon(
                deposit.status == 'received'
                    ? Icons.check_circle
                    : Icons.info_outline,
                size: 18,
              ),
              label: Text(_statusLabel(deposit.status)),
              backgroundColor: colors.secondaryContainer,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildUpiDetails(String propertyId) {
    return FutureBuilder(
      future: _propertyDetails.putIfAbsent(
        propertyId,
        () => widget.loadPropertyDetails(propertyId),
      ),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text('Property UPI details could not be loaded.'),
            ),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final data = snapshot.data;
        return PropertyUpiPaymentInfoCard(
          key: ValueKey(propertyId),
          upiId: data?['upiId'] as String?,
          qrImageUrl: data?['upiQrImageUrl'] as String?,
          displayName: data?['upiDisplayName'] as String?,
          onRecipientConfirmed: (confirmed) {
            setState(() {
              _recipientConfirmed = confirmed;
              _resetSubmission();
            });
          },
        );
      },
    );
  }

  Widget _buildSubmissionForm(SecurityDepositSummary deposit) {
    if (deposit.amountRequiredPaise == 0 ||
        deposit.status == 'not_required' ||
        deposit.status == 'received') {
      return const SizedBox.shrink();
    }
    if (deposit.pendingAttemptId != null) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(16),
          child: Text(
            'A deposit installment is awaiting landlord verification. '
            'You can submit another installment after it is reviewed.',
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
              onChanged: (_) => _resetSubmission(),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('deposit-utr-reference'),
              controller: _utrController,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(
                labelText: 'UTR / transaction reference',
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => _resetSubmission(),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const Key('pick-deposit-proof'),
              onPressed: _isSubmitting ? null : _selectProof,
              icon: const Icon(Icons.image_outlined),
              label: Text(_proof?.name ?? 'Choose proof screenshot'),
            ),
            if (_proof != null) ...[
              const SizedBox(height: 8),
              Image.memory(
                _proof!.bytes,
                height: 160,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => const Text('Preview unavailable.'),
              ),
            ],
            if (_errorMessage != null) ...[
              const SizedBox(height: 8),
              Text(
                _errorMessage!,
                key: const Key('deposit-submission-error'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            const SizedBox(height: 8),
            FilledButton.icon(
              key: const Key('submit-deposit-proof'),
              onPressed: _isSubmitting ? null : () => _submit(deposit),
              icon: _isSubmitting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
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
    return Scaffold(
      appBar: AppBar(title: const Text('Security deposit')),
      body: StreamBuilder<SecurityDepositSummary?>(
        stream: _depositStream,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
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
            );
          }
          if (snapshot.connectionState == ConnectionState.waiting &&
              !snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final deposit = snapshot.data;
          if (deposit == null) {
            return const Center(
              child: Text(
                'No security-deposit requirement exists for this lease.',
              ),
            );
          }
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _buildSummary(deposit),
              _buildUpiDetails(deposit.propertyId),
              _buildSubmissionForm(deposit),
              _buildAttempts(),
            ],
          );
        },
      ),
    );
  }
}
