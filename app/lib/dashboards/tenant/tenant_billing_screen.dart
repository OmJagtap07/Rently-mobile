import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/monthly_billing_repository.dart';
import '../../services/tenant_billing_repository.dart';
import '../../services/tenant_payment_submission_service.dart';
import '../../services/landlord_payment_profile_repository.dart';
import 'tenant_rent_payment_screen.dart';

class TenantBillingScreen extends StatefulWidget {
  TenantBillingScreen({
    super.key,
    TenantBillingRepository? repository,
    this.paymentService,
    this.paymentProfileRepository,
  }) : repository = repository ?? FirestoreTenantBillingRepository();

  final TenantBillingRepository repository;
  final TenantPaymentSubmissionService? paymentService;
  final LandlordPaymentProfileRepository? paymentProfileRepository;

  @override
  State<TenantBillingScreen> createState() => _TenantBillingScreenState();
}

class _TenantBillingScreenState extends State<TenantBillingScreen> {
  late Stream<List<TenantRentBill>> _bills;

  @override
  void initState() {
    super.initState();
    _watchBills();
  }

  void _watchBills() {
    _bills = widget.repository.watchTenantBills();
  }

  void _retry() {
    setState(_watchBills);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Rent Bills')),
      body: StreamBuilder<List<TenantRentBill>>(
        stream: _bills,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return _BillingErrorState(onRetry: _retry);
          }
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(
              child: CircularProgressIndicator(
                key: Key('tenant-bills-loading'),
              ),
            );
          }

          final bills =
              List<TenantRentBill>.of(snapshot.data ?? const <TenantRentBill>[])
                ..sort((a, b) {
                  final monthComparison = b.billingMonth.compareTo(
                    a.billingMonth,
                  );
                  return monthComparison != 0
                      ? monthComparison
                      : b.id.compareTo(a.id);
                });
          if (bills.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'No finalized bills yet.',
                  key: Key('tenant-bills-empty'),
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }

          return ListView.builder(
            padding: const EdgeInsets.symmetric(vertical: 8),
            itemCount: bills.length,
            itemBuilder: (context, index) => _TenantBillCard(
              bill: bills[index],
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => TenantBillDetailsScreen(
                    bill: bills[index],
                    billingRepository: widget.repository,
                    paymentService: widget.paymentService,
                    paymentProfileRepository: widget.paymentProfileRepository,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _TenantBillCard extends StatelessWidget {
  const _TenantBillCard({required this.bill, required this.onTap});

  final TenantRentBill bill;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      key: Key('tenant-bill-${bill.id}'),
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: ListTile(
        title: Text(
          formatBillingMonth(bill.billingMonth),
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Due ${formatBillDate(bill.dueDate)}'),
              const SizedBox(height: 4),
              _BillStatusChip(status: bill.status),
            ],
          ),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              formatPaise(bill.total),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(width: 4),
            const Icon(Icons.chevron_right),
          ],
        ),
        onTap: onTap,
      ),
    );
  }
}

class TenantBillDetailsScreen extends StatefulWidget {
  const TenantBillDetailsScreen({
    required this.bill,
    this.billingRepository,
    this.paymentService,
    this.paymentProfileRepository,
    super.key,
  });

  final TenantRentBill bill;
  final TenantBillingRepository? billingRepository;
  final TenantPaymentSubmissionService? paymentService;
  final LandlordPaymentProfileRepository? paymentProfileRepository;

  @override
  State<TenantBillDetailsScreen> createState() =>
      _TenantBillDetailsScreenState();
}

class _TenantBillDetailsScreenState extends State<TenantBillDetailsScreen> {
  StreamSubscription<List<TenantRentBill>>? _billSubscription;
  StreamSubscription<String?>? _authSubscription;
  late final TenantPaymentSubmissionService _paymentService;
  String? _authenticatedTenantId;
  TenantRentBill? _authoritativeBill;
  String? _billStatusError;
  String? _billStreamError;
  bool _statusResolved = false;
  int _refreshGeneration = 0;

  @override
  void initState() {
    super.initState();
    _paymentService =
        widget.paymentService ?? FirebaseTenantPaymentSubmissionService();
    _authenticatedTenantId = _readAuthenticatedTenantId();
    _authSubscription = _paymentService.authenticatedUserChanges.listen(
      _handleAuthenticatedUserChange,
      onError: (Object error, StackTrace stackTrace) =>
          _handleAuthenticatedUserChange(null),
    );
    final repository = widget.billingRepository;
    if (repository != null) {
      _listenForBillUpdates(_authenticatedTenantId);
    } else {
      _billStatusError = 'Could not verify the latest bill status.';
    }
    unawaited(_refreshBillFromServer());
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    _billSubscription?.cancel();
    super.dispose();
  }

  String? _readAuthenticatedTenantId() {
    try {
      return _paymentService.authenticatedTenantId;
    } on PaymentAttemptStorageException {
      return null;
    } on StateError {
      return null;
    }
  }

  bool _isCurrentTenant(String tenantId) =>
      mounted &&
      _authenticatedTenantId == tenantId &&
      _readAuthenticatedTenantId() == tenantId;

  void _handleAuthenticatedUserChange(String? tenantId) {
    if (!mounted || tenantId == _authenticatedTenantId) return;
    _authenticatedTenantId = tenantId;
    _refreshGeneration++;
    _billSubscription?.cancel();
    _authoritativeBill = null;
    setState(() {
      _statusResolved = false;
      _billStatusError = tenantId == null
          ? 'Sign in again to verify this bill.'
          : null;
      _billStreamError = null;
    });
    _listenForBillUpdates(tenantId);
  }

  void _listenForBillUpdates(String? tenantId) {
    final repository = widget.billingRepository;
    if (repository == null || tenantId == null) return;
    _billSubscription = repository.watchTenantBills().listen(
      (_) {
        if (_authenticatedTenantId == tenantId) {
          unawaited(_refreshBillFromServer());
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        if (!mounted || _authenticatedTenantId != tenantId) return;
        setState(
          () => _billStreamError = 'Bill updates are temporarily unavailable.',
        );
        unawaited(_refreshBillFromServer());
      },
    );
  }

  Future<TenantRentBill?> _refreshBillFromServer() async {
    final repository = widget.billingRepository;
    if (repository == null) return null;
    final generation = ++_refreshGeneration;
    final tenantId = _authenticatedTenantId;
    if (tenantId == null || _readAuthenticatedTenantId() != tenantId) {
      if (mounted && generation == _refreshGeneration) {
        setState(() {
          _authoritativeBill = null;
          _statusResolved = false;
          _billStatusError = 'Sign in again to verify this bill.';
        });
      }
      return null;
    }
    try {
      final bill = await repository.fetchTenantBillFromServer(widget.bill.id);
      if (!_isCurrentTenant(tenantId) || generation != _refreshGeneration) {
        final currentTenantId = _readAuthenticatedTenantId();
        if (mounted && currentTenantId != _authenticatedTenantId) {
          _handleAuthenticatedUserChange(currentTenantId);
        }
        return null;
      }
      if (bill == null) {
        setState(() {
          _statusResolved = false;
          _billStatusError = 'This bill is no longer available.';
        });
        return null;
      }
      setState(() {
        _authoritativeBill = bill;
        _statusResolved = true;
        _billStatusError = null;
        _billStreamError = null;
      });
      return bill;
    } on StateError {
      if (!mounted || generation != _refreshGeneration) return null;
      final currentTenantId = _readAuthenticatedTenantId();
      if (currentTenantId != tenantId) {
        _handleAuthenticatedUserChange(currentTenantId);
      } else {
        setState(() {
          _authoritativeBill = null;
          _statusResolved = false;
          _billStatusError = 'Could not verify the latest bill status. Sign in again or retry.';
        });
      }
      return null;
    } on Exception {
      if (!_isCurrentTenant(tenantId) || generation != _refreshGeneration) {
        final currentTenantId = _readAuthenticatedTenantId();
        if (mounted && currentTenantId != _authenticatedTenantId) {
          _handleAuthenticatedUserChange(currentTenantId);
        }
        return null;
      }
      setState(() {
        _authoritativeBill = null;
        _statusResolved = false;
        _billStatusError =
            'Could not verify the latest bill status. Check your connection '
            'and retry.';
      });
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentTenantId = _readAuthenticatedTenantId();
    final identityMatches =
        currentTenantId != null && currentTenantId == _authenticatedTenantId;
    return Scaffold(
      appBar: AppBar(title: Text(formatBillingMonth(widget.bill.billingMonth))),
      body: _TenantBillDetailsContent(
        bill: _authoritativeBill ?? widget.bill,
        statusResolved: _statusResolved && identityMatches,
        statusError: !identityMatches
            ? 'Sign in again to verify this bill.'
            : _billStatusError,
        streamError: _billStreamError,
        refreshBill: _refreshBillFromServer,
        paymentProfileRepository: widget.paymentProfileRepository,
        authenticatedTenantId: _authenticatedTenantId,
      ),
    );
  }
}

class _TenantBillDetailsContent extends StatelessWidget {
  const _TenantBillDetailsContent({
    required this.bill,
    required this.statusResolved,
    required this.statusError,
    required this.streamError,
    required this.refreshBill,
    required this.paymentProfileRepository,
    required this.authenticatedTenantId,
  });

  final TenantRentBill bill;
  final bool statusResolved;
  final String? statusError;
  final String? streamError;
  final Future<TenantRentBill?> Function() refreshBill;
  final LandlordPaymentProfileRepository? paymentProfileRepository;
  final String? authenticatedTenantId;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Status'),
            _BillStatusChip(status: statusResolved ? bill.status : 'checking'),
          ],
        ),
        if (!statusResolved || statusError != null || streamError != null) ...[
          const SizedBox(height: 8),
          Text(
            statusError ?? streamError ?? 'Checking the latest bill status...',
            key: const Key('tenant-bill-status-message'),
          ),
          if (!statusResolved)
            TextButton(
              key: const Key('retry-tenant-bill-status'),
              onPressed: () => unawaited(refreshBill()),
              child: const Text('Retry status check'),
            ),
        ],
        const SizedBox(height: 8),
        Text('Due date: ${formatBillDate(bill.dueDate)}'),
        const SizedBox(height: 16),
        Text('Bill breakdown', style: Theme.of(context).textTheme.titleMedium),
        const Text(
          'Line items form the subtotal. Fines and adjustments are shown separately.',
        ),
        const Divider(),
        for (final item in bill.lineItems)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                Expanded(child: Text(item.label)),
                Text(formatPaise(item.amount)),
              ],
            ),
          ),
        const Divider(),
        _FinancialBreakdownRow(label: 'Subtotal', amount: bill.subtotal),
        _FinancialBreakdownRow(
          label: 'Late fines added',
          amount: bill.lateFineTotal,
        ),
        _FinancialBreakdownRow(
          label: bill.adjustmentTotal < 0
              ? 'Adjustment credit'
              : 'Adjustments added',
          amount: bill.adjustmentTotal,
        ),
        const Divider(),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Total payable',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            Text(
              formatPaise(bill.total),
              key: const Key('tenant-bill-total'),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ],
        ),
        const SizedBox(height: 24),
        _TenantUpiPaymentSection(
          key: ValueKey('${bill.id}:${authenticatedTenantId ?? 'signed-out'}'),
          bill: bill,
          statusResolved: statusResolved,
          refreshBill: refreshBill,
          paymentProfileRepository: paymentProfileRepository,
        ),
      ],
    );
  }
}

class _TenantUpiPaymentSection extends StatelessWidget {
  const _TenantUpiPaymentSection({
    required this.bill,
    required this.statusResolved,
    required this.refreshBill,
    required this.paymentProfileRepository,
    super.key,
  });

  final TenantRentBill bill;
  final bool statusResolved;
  final Future<TenantRentBill?> Function() refreshBill;
  final LandlordPaymentProfileRepository? paymentProfileRepository;

  @override
  Widget build(BuildContext context) {
    if (!statusResolved) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Checking the latest bill status before payment.'),
              TextButton(
                key: const Key('retry-tenant-bill-status'),
                onPressed: () => unawaited(refreshBill()),
                child: const Text('Retry status check'),
              ),
            ],
          ),
        ),
      );
    }
    if (!const {'finalized', 'due', 'overdue'}.contains(bill.status)) {
      return const SizedBox.shrink();
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Pay rent by UPI',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            const Text(
              'Choose a UPI app, scan a QR code, or copy payment details.',
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const Key('open-rent-payment-options'),
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => TenantRentPaymentScreen(bill: bill),
                ),
              ),
              icon: const Icon(Icons.account_balance_wallet_outlined),
              label: Text('Pay rent (${formatPaise(bill.total)})'),
            ),
          ],
        ),
      ),
    );
  }
}

class _FinancialBreakdownRow extends StatelessWidget {
  const _FinancialBreakdownRow({required this.label, required this.amount});

  final String label;
  final int amount;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [Text(label), Text(formatPaise(amount))],
      ),
    );
  }
}

class _BillStatusChip extends StatelessWidget {
  const _BillStatusChip({required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    final label = switch (status) {
      'payment_pending' => 'Payment pending',
      'paid' => 'Paid',
      'overdue' => 'Overdue',
      'due' => 'Due',
      'checking' => 'Checking',
      'unavailable' => 'Unavailable',
      _ => 'Finalized',
    };
    final color = switch (status) {
      'paid' => Colors.green,
      'overdue' => Colors.red,
      'due' => Colors.orange,
      'payment_pending' => Colors.blue,
      'checking' || 'unavailable' => Colors.grey,
      _ => Colors.grey,
    };

    return Chip(
      label: Text(label),
      visualDensity: VisualDensity.compact,
      backgroundColor: color.withValues(alpha: 0.12),
      labelStyle: TextStyle(color: color.shade800),
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
  }
}

class _BillingErrorState extends StatelessWidget {
  const _BillingErrorState({required this.onRetry});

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
              'Could not load your bills. Check your connection and try again.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            ElevatedButton(
              key: const Key('retry-tenant-bills'),
              onPressed: onRetry,
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}

String formatBillingMonth(String billingMonth) {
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

String formatBillDate(String dueDate) {
  final date = DateTime.tryParse(dueDate);
  if (date == null) return dueDate;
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
  return '${date.day} ${months[date.month - 1]} ${date.year}';
}
