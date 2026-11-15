import 'package:flutter/material.dart';

import '../../services/landlord_payment_history_repository.dart';
import '../../services/monthly_billing_repository.dart';

const _allPaymentsFilter = '__all__';

class LandlordPaymentHistoryScreen extends StatefulWidget {
  LandlordPaymentHistoryScreen({
    super.key,
    LandlordPaymentHistoryRepository? repository,
  }) : repository = repository ?? FirebaseLandlordPaymentHistoryRepository();

  final LandlordPaymentHistoryRepository repository;

  @override
  State<LandlordPaymentHistoryScreen> createState() =>
      _LandlordPaymentHistoryScreenState();
}

class _LandlordPaymentHistoryScreenState
    extends State<LandlordPaymentHistoryScreen> {
  late Stream<List<LandlordPaymentHistoryEntry>> _payments;
  String _statusFilter = _allPaymentsFilter;
  String _propertyFilter = _allPaymentsFilter;
  String _monthFilter = _allPaymentsFilter;

  @override
  void initState() {
    super.initState();
    _watchPayments();
  }

  void _watchPayments() {
    _payments = widget.repository.watchPayments();
  }

  @override
  void didUpdateWidget(covariant LandlordPaymentHistoryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.repository, widget.repository)) {
      _watchPayments();
    }
  }

  void _retry() {
    setState(_watchPayments);
  }

  List<LandlordPaymentHistoryEntry> _filtered(
    List<LandlordPaymentHistoryEntry> payments, {
    required String propertyFilter,
    required String monthFilter,
  }) {
    return payments
        .where((payment) {
          return (_statusFilter == _allPaymentsFilter ||
                  payment.status == _statusFilter) &&
              (propertyFilter == _allPaymentsFilter ||
                  payment.propertyId == propertyFilter) &&
              (monthFilter == _allPaymentsFilter ||
                  payment.billingMonth == monthFilter);
        })
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Payment History')),
      body: StreamBuilder<List<LandlordPaymentHistoryEntry>>(
        stream: _payments,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return _PaymentHistoryErrorState(onRetry: _retry);
          }
          if (snapshot.connectionState == ConnectionState.waiting &&
              !snapshot.hasData) {
            return const Center(
              child: CircularProgressIndicator(
                key: Key('landlord-payment-history-loading'),
              ),
            );
          }
          final payments =
              snapshot.data ?? const <LandlordPaymentHistoryEntry>[];
          final propertyNames = <String, String>{};
          final months = <String>{};
          for (final payment in payments) {
            final propertyId = payment.propertyId;
            if (propertyId != null) {
              propertyNames[propertyId] = payment.propertyName;
            }
            if (payment.billingMonth != null) months.add(payment.billingMonth!);
          }
          final validPropertyFilter = propertyNames.containsKey(_propertyFilter)
              ? _propertyFilter
              : _allPaymentsFilter;
          final validMonthFilter = months.contains(_monthFilter)
              ? _monthFilter
              : _allPaymentsFilter;
          final filtered = _filtered(
            payments,
            propertyFilter: validPropertyFilter,
            monthFilter: validMonthFilter,
          );
          return Column(
            children: [
              _PaymentHistoryFilters(
                statusFilter: _statusFilter,
                propertyFilter: validPropertyFilter,
                monthFilter: validMonthFilter,
                properties: propertyNames,
                months: months.toList()
                  ..sort((left, right) => right.compareTo(left)),
                onStatusChanged: (value) =>
                    setState(() => _statusFilter = value ?? _allPaymentsFilter),
                onPropertyChanged: (value) => setState(
                  () => _propertyFilter = value ?? _allPaymentsFilter,
                ),
                onMonthChanged: (value) =>
                    setState(() => _monthFilter = value ?? _allPaymentsFilter),
              ),
              Expanded(
                child: filtered.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            payments.isEmpty
                                ? 'No payment attempts yet.'
                                : 'No payments match these filters.',
                            key: const Key('landlord-payment-history-empty'),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      )
                    : ListView.builder(
                        key: const Key('landlord-payment-history-list'),
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                        itemCount: filtered.length,
                        itemBuilder: (context, index) =>
                            _PaymentHistoryCard(payment: filtered[index]),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _PaymentHistoryFilters extends StatelessWidget {
  const _PaymentHistoryFilters({
    required this.statusFilter,
    required this.propertyFilter,
    required this.monthFilter,
    required this.properties,
    required this.months,
    required this.onStatusChanged,
    required this.onPropertyChanged,
    required this.onMonthChanged,
  });

  final String statusFilter;
  final String propertyFilter;
  final String monthFilter;
  final Map<String, String> properties;
  final List<String> months;
  final ValueChanged<String?> onStatusChanged;
  final ValueChanged<String?> onPropertyChanged;
  final ValueChanged<String?> onMonthChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  key: const Key('landlord-payment-status-filter'),
                  initialValue: statusFilter,
                  decoration: const InputDecoration(labelText: 'Status'),
                  items: const [
                    DropdownMenuItem(
                      value: _allPaymentsFilter,
                      child: Text('All statuses'),
                    ),
                    DropdownMenuItem(
                      value: 'pending_verification',
                      child: Text('Pending'),
                    ),
                    DropdownMenuItem(
                      value: 'verified',
                      child: Text('Verified'),
                    ),
                    DropdownMenuItem(
                      value: 'rejected',
                      child: Text('Rejected'),
                    ),
                  ],
                  onChanged: onStatusChanged,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: DropdownButtonFormField<String>(
                  key: const Key('landlord-payment-property-filter'),
                  initialValue: propertyFilter,
                  decoration: const InputDecoration(labelText: 'Property'),
                  isExpanded: true,
                  items: [
                    const DropdownMenuItem(
                      value: _allPaymentsFilter,
                      child: Text('All properties'),
                    ),
                    for (final property in properties.entries)
                      DropdownMenuItem(
                        value: property.key,
                        child: Text(
                          property.value,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: onPropertyChanged,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            key: const Key('landlord-payment-month-filter'),
            initialValue: monthFilter,
            decoration: const InputDecoration(labelText: 'Billing month'),
            isExpanded: true,
            items: [
              const DropdownMenuItem(
                value: _allPaymentsFilter,
                child: Text('All billing months'),
              ),
              for (final month in months)
                DropdownMenuItem(
                  value: month,
                  child: Text(_formatMonth(month)),
                ),
            ],
            onChanged: onMonthChanged,
          ),
        ],
      ),
    );
  }
}

class _PaymentHistoryCard extends StatelessWidget {
  const _PaymentHistoryCard({required this.payment});

  final LandlordPaymentHistoryEntry payment;

  @override
  Widget build(BuildContext context) {
    return Card(
      key: Key('landlord-payment-history-${payment.paymentId}'),
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        title: Text(
          payment.tenantName,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${payment.propertyName} • ${payment.unitLabel}'),
              Text('Billing month: ${_formatMonth(payment.billingMonth)}'),
              Text('Amount: ${formatPaise(payment.amountPaise)}'),
              const SizedBox(height: 4),
              _PaymentStatusChip(status: payment.status),
              const SizedBox(height: 4),
              Text('Submitted: ${_formatDate(payment.submittedAt)}'),
              if (payment.reviewedAt != null)
                Text('Landlord decision: ${_formatDate(payment.reviewedAt!)}'),
              if (payment.leaseStatus == 'ended')
                const Text('Historical lease'),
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
  LandlordPaymentHistoryEntry payment,
) {
  showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      key: Key('landlord-payment-history-details-${payment.paymentId}'),
      title: Text(payment.tenantName),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Property: ${payment.propertyName}'),
            Text('Unit/room: ${payment.unitLabel}'),
            Text('Billing month: ${_formatMonth(payment.billingMonth)}'),
            Text('Amount: ${formatPaise(payment.amountPaise)}'),
            Text('Status: ${_statusLabel(payment.status)}'),
            Text('UTR/reference: ${payment.transactionRef ?? 'Unavailable'}'),
            Text('Submitted: ${_formatDate(payment.submittedAt)}'),
            if (payment.reviewedAt != null)
              Text('Landlord decision: ${_formatDate(payment.reviewedAt!)}'),
            if (payment.rejectionReason != null)
              Text('Rejection reason: ${payment.rejectionReason}'),
            if (payment.rejectionExplanation != null)
              Text('Explanation: ${payment.rejectionExplanation}'),
            const SizedBox(height: 12),
            if (payment.proofUrl == null)
              const Text('Proof screenshot is unavailable.')
            else
              InkWell(
                key: Key('landlord-payment-proof-${payment.paymentId}'),
                onTap: () => _showProof(context, payment),
                child: Image.network(
                  payment.proofUrl!,
                  key: Key('landlord-payment-proof-image-${payment.paymentId}'),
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

void _showProof(BuildContext context, LandlordPaymentHistoryEntry payment) {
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
          key: Key('landlord-payment-proof-full-${payment.paymentId}'),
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
    final color = switch (status) {
      'verified' => Colors.green,
      'rejected' => Colors.red,
      _ => Colors.orange,
    };
    return Chip(
      key: Key('landlord-payment-history-status-$status'),
      label: Text(_statusLabel(status)),
      backgroundColor: color.withValues(alpha: 0.12),
      side: BorderSide(color: color.withValues(alpha: 0.35)),
      visualDensity: VisualDensity.compact,
    );
  }
}

String _statusLabel(String status) => switch (status) {
  'pending_verification' => 'Pending verification',
  'verified' => 'Verified',
  'rejected' => 'Rejected',
  _ => 'Unknown',
};

String _formatMonth(String? month) {
  if (month == null) return 'Unavailable';
  final parts = month.split('-');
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
  final monthNumber = int.parse(parts[1]);
  return '${months[monthNumber - 1]} ${parts[0]}';
}

String _formatDate(DateTime value) {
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
              'Could not load payment history. Check your connection and '
              'try again.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            ElevatedButton(
              key: const Key('retry-landlord-payment-history'),
              onPressed: onRetry,
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}
