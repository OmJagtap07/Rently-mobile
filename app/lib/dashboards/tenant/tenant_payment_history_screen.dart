import 'package:flutter/material.dart';

import '../../services/monthly_billing_repository.dart';
import '../../services/tenant_payment_history_repository.dart';

class TenantPaymentHistoryScreen extends StatefulWidget {
  TenantPaymentHistoryScreen({
    super.key,
    TenantPaymentHistoryRepository? repository,
  }) : repository = repository ?? FirestoreTenantPaymentHistoryRepository();

  final TenantPaymentHistoryRepository repository;

  @override
  State<TenantPaymentHistoryScreen> createState() =>
      _TenantPaymentHistoryScreenState();
}

class _TenantPaymentHistoryScreenState
    extends State<TenantPaymentHistoryScreen> {
  late Stream<List<TenantPaymentHistoryEntry>> _payments;

  @override
  void initState() {
    super.initState();
    _watchPayments();
  }

  void _watchPayments() {
    _payments = widget.repository.watchTenantPayments();
  }

  @override
  void didUpdateWidget(covariant TenantPaymentHistoryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.repository, widget.repository)) {
      _watchPayments();
    }
  }

  void _retry() {
    setState(_watchPayments);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Payment History')),
      body: StreamBuilder<List<TenantPaymentHistoryEntry>>(
        stream: _payments,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return _PaymentHistoryErrorState(onRetry: _retry);
          }
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(
              child: CircularProgressIndicator(
                key: Key('tenant-payment-history-loading'),
              ),
            );
          }
          final payments = snapshot.data ?? const [];
          if (payments.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'No payment attempts yet.',
                  key: Key('tenant-payment-history-empty'),
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          return ListView.builder(
            key: const Key('tenant-payment-history-list'),
            padding: const EdgeInsets.all(12),
            itemCount: payments.length,
            itemBuilder: (context, index) =>
                _PaymentHistoryCard(payment: payments[index]),
          );
        },
      ),
    );
  }
}

class _PaymentHistoryErrorState extends StatelessWidget {
  const _PaymentHistoryErrorState({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Could not load your payment history. Check your connection '
              'and try again.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            ElevatedButton(
              key: const Key('retry-tenant-payment-history'),
              onPressed: onRetry,
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}

class _PaymentHistoryCard extends StatelessWidget {
  const _PaymentHistoryCard({required this.payment});

  final TenantPaymentHistoryEntry payment;

  @override
  Widget build(BuildContext context) {
    return Card(
      key: Key('tenant-payment-${payment.paymentId}'),
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        title: Text(
          _formatBillingMonth(payment.billingMonth),
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Amount: ${formatPaise(payment.amountPaise)}'),
              const SizedBox(height: 6),
              _PaymentStatusChip(status: payment.status),
              const SizedBox(height: 6),
              Text('Submitted: ${_formatPaymentDate(payment.submittedAt)}'),
            ],
          ),
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _showPaymentDetails(context, payment),
      ),
    );
  }
}

void _showPaymentDetails(
  BuildContext context,
  TenantPaymentHistoryEntry payment,
) {
  showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      key: Key('tenant-payment-details-${payment.paymentId}'),
      title: Text(_formatBillingMonth(payment.billingMonth)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Amount: ${formatPaise(payment.amountPaise)}'),
            const SizedBox(height: 8),
            _PaymentStatusChip(status: payment.status),
            const SizedBox(height: 8),
            Text('UTR/reference: ${payment.transactionRef}'),
            const SizedBox(height: 8),
            Text('Payment date: ${payment.paymentDate}'),
            if (payment.note?.isNotEmpty == true) ...[
              const SizedBox(height: 8),
              Text('Note: ${payment.note}'),
            ],
            if (payment.amountMismatch) ...[
              const SizedBox(height: 8),
              Text(
                'The screenshot amount differed from the bill amount.',
                key: Key('tenant-payment-amount-warning-${payment.paymentId}'),
              ),
            ],
            const SizedBox(height: 8),
            Text('Submitted: ${_formatPaymentDate(payment.submittedAt)}'),
            if (payment.reviewedAt != null) ...[
              const SizedBox(height: 8),
              Text(
                'Landlord decision: ${_formatPaymentDate(payment.reviewedAt!)}',
              ),
            ],
            if (payment.rejectionReason != null) ...[
              const SizedBox(height: 8),
              Text('Rejection reason: ${payment.rejectionReason}'),
            ],
            if (payment.rejectionExplanation != null) ...[
              const SizedBox(height: 8),
              Text('Explanation: ${payment.rejectionExplanation}'),
            ],
            const SizedBox(height: 12),
            if (payment.proofUrl == null)
              const Text('Proof screenshot is unavailable.')
            else
              InkWell(
                key: Key('tenant-payment-proof-${payment.paymentId}'),
                onTap: () => _showProof(context, payment),
                child: Image.network(
                  payment.proofUrl!,
                  key: Key('tenant-payment-proof-image-${payment.paymentId}'),
                  height: 180,
                  width: 280,
                  fit: BoxFit.contain,
                  errorBuilder: (context, error, stackTrace) => const SizedBox(
                    height: 180,
                    child: Center(
                      child: Text('Proof screenshot could not be loaded.'),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}

void _showProof(BuildContext context, TenantPaymentHistoryEntry payment) {
  final proofUrl = payment.proofUrl;
  if (proofUrl == null) return;
  showDialog<void>(
    context: context,
    builder: (context) => Dialog(
      child: InteractiveViewer(
        minScale: 0.5,
        maxScale: 4,
        child: Image.network(
          proofUrl,
          key: Key('tenant-payment-proof-full-${payment.paymentId}'),
          fit: BoxFit.contain,
          errorBuilder: (context, error, stackTrace) => const Padding(
            padding: EdgeInsets.all(24),
            child: Text('Proof screenshot could not be loaded.'),
          ),
        ),
      ),
    ),
  );
}

class _PaymentStatusChip extends StatelessWidget {
  const _PaymentStatusChip({required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (status) {
      'verified' => ('Verified', Colors.green),
      'rejected' => ('Rejected', Colors.red),
      _ => ('Pending confirmation', Colors.orange),
    };
    return Chip(
      key: Key('tenant-payment-status-$status'),
      label: Text(label),
      backgroundColor: color.withValues(alpha: 0.12),
      side: BorderSide(color: color.withValues(alpha: 0.35)),
      visualDensity: VisualDensity.compact,
    );
  }
}

String _formatBillingMonth(String billingMonth) {
  final parts = billingMonth.split('-');
  final date = DateTime(int.parse(parts[0]), int.parse(parts[1]));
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
  return '${months[date.month - 1]} ${date.year}';
}

String _formatPaymentDate(DateTime value) {
  final date = value.toUtc();
  final datePart =
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';
  final timePart =
      '${date.hour.toString().padLeft(2, '0')}:'
      '${date.minute.toString().padLeft(2, '0')} UTC';
  return '$datePart $timePart';
}
