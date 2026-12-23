import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';

import '../../design_system/rently_currency.dart';
import '../../services/security_deposit_repository.dart';

class LandlordSecurityDepositScreen extends StatefulWidget {
  const LandlordSecurityDepositScreen({required this.repository, super.key});

  final SecurityDepositRepository repository;

  @override
  State<LandlordSecurityDepositScreen> createState() =>
      _LandlordSecurityDepositScreenState();
}

class _LandlordSecurityDepositScreenState
    extends State<LandlordSecurityDepositScreen> {
  late Stream<List<SecurityDepositSummary>> _deposits;
  late Stream<List<SecurityDepositAttempt>> _pendingAttempts;
  String? _busyAttemptId;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() {
    setState(() {
      _deposits = widget.repository.watchLandlordDeposits();
      _pendingAttempts = widget.repository.watchPendingLandlordAttempts();
    });
  }

  String _statusLabel(String status) => switch (status) {
    'not_required' => 'No deposit required',
    'unpaid' => 'Awaiting payment',
    'partially_received' => 'Partially received',
    'pending_verification' => 'Proof awaiting verification',
    'received' => 'Received',
    _ => 'Status unavailable',
  };

  String _error(Object error) {
    if (error is FirebaseFunctionsException) {
      return switch (error.code) {
        'unauthenticated' =>
          'Your session expired. Sign in again before reviewing deposits.',
        'permission-denied' =>
          'Only the owning landlord can review these deposits.',
        'failed-precondition' || 'not-found' =>
          'This attempt is no longer awaiting review. Refresh the list.',
        'unavailable' || 'deadline-exceeded' =>
          'The result may be uncertain. Refresh before retrying.',
        _ => 'Could not update the deposit. Refresh and retry.',
      };
    }
    if (error is FirebaseException) {
      return error.code == 'permission-denied'
          ? 'Only the owning landlord can view these deposits.'
          : 'Could not load deposits. Check your connection and retry.';
    }
    if (error is StateError || error is FormatException) {
      return error.toString().replaceFirst('Bad state: ', '');
    }
    return 'Could not load deposits. Check your connection and retry.';
  }

  String _submittedAt(DateTime date) {
    final local = date.toLocal();
    return '${local.year}-${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')}';
  }

  Future<String?> _rejectionReason() async {
    return showDialog<String>(
      context: context,
      builder: (_) => const _DepositRejectionDialog(),
    );
  }

  Future<void> _review(
    SecurityDepositAttempt attempt, {
    required String decision,
    String? rejectionReason,
  }) async {
    if (_busyAttemptId != null) return;
    setState(() => _busyAttemptId = attempt.id);
    try {
      await widget.repository.review(
        attemptId: attempt.id,
        decision: decision,
        rejectionReason: rejectionReason,
      );
      if (!mounted) return;
      setState(() => _busyAttemptId = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            decision == 'accept' ? 'Deposit installment verified.' : 'Deposit installment rejected. The tenant can submit a replacement.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _busyAttemptId = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_error(error)),
          action: SnackBarAction(label: 'Refresh', onPressed: _refresh),
        ),
      );
    }
  }

  Future<void> _reject(SecurityDepositAttempt attempt) async {
    final reason = await _rejectionReason();
    if (reason == null || !mounted) return;
    await _review(attempt, decision: 'reject', rejectionReason: reason);
  }

  Widget _buildDepositStatuses() {
    return StreamBuilder<List<SecurityDepositSummary>>(
      stream: _deposits,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _loadError(snapshot.error!);
        }
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final deposits = snapshot.data ?? const <SecurityDepositSummary>[];
        if (deposits.isEmpty) {
          return const Padding(
            padding: EdgeInsets.all(16),
            child: Text('No security deposits have been configured yet.'),
          );
        }
        return Column(
          children: [
            for (final deposit in deposits)
              Card(
                key: Key('landlord-deposit-${deposit.leaseId}'),
                child: ListTile(
                  leading: const Icon(Icons.lock_outline),
                  title: Text(
                    deposit.tenantName.isEmpty
                        ? 'Tenant ${deposit.tenantId}'
                        : deposit.tenantName,
                  ),
                  subtitle: Text(
                    '${deposit.propertyName} • Room ${deposit.roomNumber}\n'
                    'Required ${formatIndianRupeesFromPaise(deposit.amountRequiredPaise)}'
                    ' • Verified ${formatIndianRupeesFromPaise(deposit.amountVerifiedPaise)}\n'
                    '${_statusLabel(deposit.status)}',
                  ),
                  isThreeLine: true,
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildPendingAttempt(SecurityDepositAttempt attempt) {
    final busy = _busyAttemptId != null;
    return Card(
      key: Key('landlord-deposit-attempt-${attempt.id}'),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              attempt.tenantName.isEmpty
                  ? 'Tenant ${attempt.tenantId}'
                  : attempt.tenantName,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text('${attempt.propertyName} • Room ${attempt.roomNumber}'),
            const SizedBox(height: 8),
            Text(
              'Amount submitted: ${formatIndianRupeesFromPaise(attempt.amountPaise)}',
            ),
            Text('Payment date: ${attempt.paymentDate}'),
            Text('UTR: ${attempt.transactionRef}'),
            Text('Submitted: ${_submittedAt(attempt.submittedAt)}'),
            if (attempt.note?.isNotEmpty == true)
              Text('Tenant note: ${attempt.note}'),
            if (attempt.amountMismatch)
              Text(
                'Screenshot amount differs: '
                '${formatIndianRupeesFromPaise(attempt.screenshotAmountPaise!)}',
                key: Key('deposit-amount-warning-${attempt.id}'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (attempt.duplicateUtrDetected)
              Text(
                'This UTR was already used on another payment.',
                key: Key('deposit-duplicate-utr-warning-${attempt.id}'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            const SizedBox(height: 8),
            InkWell(
              key: Key('landlord-deposit-proof-${attempt.id}'),
              onTap: () => showDialog<void>(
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
              child: Image.network(
                attempt.proofUrl,
                height: 150,
                width: double.infinity,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => const SizedBox(
                  height: 80,
                  child: Center(
                    child: Text('Proof image could not be loaded.'),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    key: Key('reject-deposit-${attempt.id}'),
                    onPressed: busy ? null : () => _reject(attempt),
                    child: const Text('Reject'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    key: Key('verify-deposit-${attempt.id}'),
                    onPressed: busy
                        ? null
                        : () => _review(attempt, decision: 'accept'),
                    icon: _busyAttemptId == attempt.id
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.check),
                    label: const Text('Confirm received'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPendingQueue() {
    return StreamBuilder<List<SecurityDepositAttempt>>(
      stream: _pendingAttempts,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _loadError(snapshot.error!);
        }
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final attempts = snapshot.data ?? const <SecurityDepositAttempt>[];
        if (attempts.isEmpty) {
          return const Padding(
            padding: EdgeInsets.all(16),
            child: Text('No deposit proofs are awaiting verification.'),
          );
        }
        return Column(
          children: attempts.map(_buildPendingAttempt).toList(growable: false),
        );
      },
    );
  }

  Widget _loadError(Object error) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_error(error)),
          TextButton.icon(
            onPressed: _refresh,
            icon: const Icon(Icons.refresh),
            label: const Text('Retry'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: () async => _refresh(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Security deposit status',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              IconButton(
                tooltip: 'Refresh security deposits',
                onPressed: _refresh,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          _buildDepositStatuses(),
          const SizedBox(height: 20),
          Text(
            'Proofs awaiting verification',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          _buildPendingQueue(),
        ],
      ),
    );
  }
}

class _DepositRejectionDialog extends StatefulWidget {
  const _DepositRejectionDialog();

  @override
  State<_DepositRejectionDialog> createState() =>
      _DepositRejectionDialogState();
}

class _DepositRejectionDialogState extends State<_DepositRejectionDialog> {
  final _formKey = GlobalKey<FormState>();
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Reject deposit installment'),
      content: Form(
        key: _formKey,
        child: TextFormField(
          controller: _controller,
          key: const Key('deposit-rejection-reason'),
          maxLength: 500,
          maxLines: 3,
          decoration: const InputDecoration(
            labelText: 'Reason',
            hintText: 'Enter at least 3 characters',
          ),
          validator: (value) {
            final length = value?.trim().length ?? 0;
            return length < 3 || length > 500
                ? 'Enter a reason between 3 and 500 characters.'
                : null;
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('confirm-deposit-rejection'),
          onPressed: () {
            if (!_formKey.currentState!.validate()) return;
            Navigator.pop(context, _controller.text.trim());
          },
          child: const Text('Reject'),
        ),
      ],
    );
  }
}
