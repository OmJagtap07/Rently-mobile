import 'dart:typed_data';

import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:url_launcher/url_launcher.dart';

import '../../design_system/rently_currency.dart';
import '../../services/security_deposit_repository.dart';
import '../../services/tenant_billing_repository.dart';
import '../../services/tenant_payment_history_repository.dart';
import 'tenant_billing_screen.dart';

class TenantMyRentScreen extends StatefulWidget {
  const TenantMyRentScreen({
    required this.propertyName,
    required this.unitLabel,
    required this.address,
    required this.joiningDate,
    required this.monthlyRentPaise,
    required this.rentDueDay,
    required this.landlordName,
    required this.landlordPhone,
    this.landlordContactError,
    required this.billingRepository,
    required this.paymentHistoryRepository,
    required this.securityDeposit,
    required this.securityDepositError,
    super.key,
  });

  final String propertyName;
  final String unitLabel;
  final String address;
  final String joiningDate;
  final int? monthlyRentPaise;
  final int? rentDueDay;
  final String landlordName;
  final String landlordPhone;
  final String? landlordContactError;
  final TenantBillingRepository billingRepository;
  final TenantPaymentHistoryRepository paymentHistoryRepository;
  final SecurityDepositSummary? securityDeposit;
  final String? securityDepositError;

  @override
  State<TenantMyRentScreen> createState() => _TenantMyRentScreenState();
}

enum _RentHistoryFilter { all, settled, pending, rejected }

class _TenantMyRentScreenState extends State<TenantMyRentScreen> {
  _RentHistoryFilter _filter = _RentHistoryFilter.all;
  int? _selectedYear;
  late Stream<List<TenantRentBill>> _bills;
  late Stream<List<TenantPaymentHistoryEntry>> _payments;

  @override
  void initState() {
    super.initState();
    _watchData();
  }

  @override
  void didUpdateWidget(covariant TenantMyRentScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.billingRepository, widget.billingRepository) ||
        !identical(
          oldWidget.paymentHistoryRepository,
          widget.paymentHistoryRepository,
        )) {
      _watchData();
    }
  }

  void _watchData() {
    _bills = widget.billingRepository.watchTenantBills();
    _payments = widget.paymentHistoryRepository.watchTenantPayments();
  }

  Future<void> _contactLandlord({required bool whatsapp}) async {
    final digits = widget.landlordPhone.replaceAll(RegExp(r'\D'), '');
    final number = digits.length == 10 ? '91$digits' : digits;
    final uri = whatsapp
        ? Uri.https('wa.me', '/$number')
        : Uri(scheme: 'tel', path: widget.landlordPhone);
    try {
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!mounted || launched) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            whatsapp
                ? 'Could not open WhatsApp.'
                : 'Could not open the phone app.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not contact the landlord: $error')),
      );
    }
  }

  Future<void> _downloadHistory(
    List<TenantRentBill> bills,
    List<TenantPaymentHistoryEntry> payments,
  ) async {
    final document = pw.Document();
    document.addPage(
      pw.MultiPage(
        build: (context) => [
          pw.Text(
            'Rent payment history',
            style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 8),
          pw.Text('${widget.propertyName} · ${widget.unitLabel}'),
          pw.SizedBox(height: 16),
          pw.TableHelper.fromTextArray(
            headers: const ['Month', 'Amount', 'Status', 'Date', 'UTR'],
            data: _historyRows(bills, payments)
                .map(
                  (row) => [
                    _monthLabel(row.billingMonth),
                    formatIndianRupeesFromPaise(row.amountPaise),
                    row.statusLabel,
                    row.dateLabel,
                    row.transactionRef,
                  ],
                )
                .toList(growable: false),
          ),
        ],
      ),
    );
    try {
      final result = await FileSaver.instance.saveAs(
        name: 'rently-rent-history',
        bytes: Uint8List.fromList(await document.save()),
        fileExtension: 'pdf',
        mimeType: MimeType.pdf,
        dialogTitle: 'Save rent history PDF',
      );
      if (!mounted || result == null || result.isEmpty) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Rent history PDF saved successfully.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not save rent history PDF: $error')),
      );
    }
  }

  Future<void> _downloadFullHistory() async {
    try {
      final bills = await _bills.first;
      final payments = await _payments.first;
      if (mounted) await _downloadHistory(bills, payments);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not load rent history: $error')),
      );
    }
  }

  Future<void> _downloadReceipt(_RentHistoryRow row) async {
    final document = pw.Document();
    document.addPage(
      pw.Page(
        build: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              'Rent payment receipt',
              style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 16),
            pw.Text('${widget.propertyName} · ${widget.unitLabel}'),
            pw.Text('Billing month: ${_monthLabel(row.billingMonth)}'),
            pw.Text('Amount: ${formatIndianRupeesFromPaise(row.amountPaise)}'),
            pw.Text('Status: ${row.statusLabel}'),
            if (row.transactionRef.isNotEmpty)
              pw.Text('UTR: ${row.transactionRef}'),
            pw.Text('Payment date: ${row.dateLabel}'),
          ],
        ),
      ),
    );
    try {
      final result = await FileSaver.instance.saveAs(
        name: 'rently-rent-receipt-${row.billingMonth}',
        bytes: Uint8List.fromList(await document.save()),
        fileExtension: 'pdf',
        mimeType: MimeType.pdf,
        dialogTitle: 'Save rent receipt',
      );
      if (!mounted || result == null || result.isEmpty) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Receipt saved successfully.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not save receipt: $error')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('My Rent'),
        actions: [
          IconButton(
            key: const Key('tenant-rent-history-download'),
            tooltip: 'Download full history (PDF)',
            onPressed: _downloadFullHistory,
            icon: const Icon(Icons.download_outlined),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${widget.propertyName} · ${widget.unitLabel}',
                    style: theme.textTheme.titleMedium,
                  ),
                  if (widget.address.trim().isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      widget.address,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 24,
                    runSpacing: 12,
                    children: [
                      _LeaseFact(
                        label: 'Start date',
                        value: _formatDate(widget.joiningDate),
                      ),
                      _LeaseFact(
                        label: 'Monthly rent',
                        value: widget.monthlyRentPaise == null
                            ? 'Not available'
                            : formatIndianRupeesFromPaise(
                                widget.monthlyRentPaise!,
                              ),
                        emphasized: true,
                      ),
                    ],
                  ),
                  const Divider(height: 24),
                  Text(
                    widget.rentDueDay == null
                        ? 'Monthly rent due date is not set'
                        : 'Rent due on the ${_ordinal(widget.rentDueDay!)} '
                              'of each month',
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 12),
                  _SecurityDepositSummary(
                    deposit: widget.securityDeposit,
                    error: widget.securityDepositError,
                  ),
                  const Divider(height: 24),
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Landlord',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                            Text(
                              widget.landlordName,
                              style: theme.textTheme.titleSmall,
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Call landlord',
                        onPressed: widget.landlordPhone.trim().isEmpty
                            ? null
                            : () => _contactLandlord(whatsapp: false),
                        icon: const Icon(Icons.call_outlined),
                      ),
                      IconButton(
                        tooltip: 'WhatsApp landlord',
                        onPressed: widget.landlordPhone.trim().isEmpty
                            ? null
                            : () => _contactLandlord(whatsapp: true),
                        icon: const Icon(Icons.chat_outlined),
                      ),
                    ],
                  ),
                  if (widget.landlordContactError?.isNotEmpty == true)
                    Text(
                      'Could not load landlord contact: '
                      '${widget.landlordContactError}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                  if (widget.landlordPhone.trim().isEmpty &&
                      widget.landlordContactError?.isNotEmpty != true)
                    Text(
                      'Landlord contact details are not available.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Payment History',
                  style: theme.textTheme.titleLarge,
                ),
              ),
              IconButton(
                tooltip: 'Refresh payment history',
                onPressed: () => setState(_watchData),
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _filterChips(theme),
          const SizedBox(height: 12),
          StreamBuilder<List<TenantRentBill>>(
            stream: _bills,
            builder: (context, billSnapshot) {
              if (billSnapshot.hasError) {
                return _HistoryMessage(
                  message: 'Could not load rent bills. Pull to retry.',
                );
              }
              if (billSnapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              return StreamBuilder<List<TenantPaymentHistoryEntry>>(
                stream: _payments,
                builder: (context, paymentSnapshot) {
                  if (paymentSnapshot.hasError) {
                    return const _HistoryMessage(
                      message:
                          'Could not load payment history. Check your '
                          'connection and retry.',
                    );
                  }
                  if (paymentSnapshot.connectionState ==
                      ConnectionState.waiting) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final allRows = _historyRows(
                    billSnapshot.data ?? const [],
                    paymentSnapshot.data ?? const [],
                  );
                  final years =
                      allRows
                          .map(
                            (row) =>
                                int.tryParse(row.billingMonth.substring(0, 4)),
                          )
                          .whereType<int>()
                          .toSet()
                          .toList()
                        ..sort((left, right) => right.compareTo(left));
                  final selectedYear = years.contains(_selectedYear)
                      ? _selectedYear
                      : null;
                  final rows = allRows
                      .where(_matchesFilter)
                      .where(
                        (row) =>
                            selectedYear == null ||
                            row.billingMonth.startsWith('$selectedYear-'),
                      )
                      .toList(growable: false);
                  return Column(
                    children: [
                      Align(
                        alignment: Alignment.centerRight,
                        child: DropdownButton<int?>(
                          key: const Key('tenant-rent-history-year'),
                          value: selectedYear,
                          items: [
                            const DropdownMenuItem<int?>(
                              value: null,
                              child: Text('All years'),
                            ),
                            for (final year in years)
                              DropdownMenuItem<int?>(
                                value: year,
                                child: Text('$year'),
                              ),
                          ],
                          onChanged: (year) =>
                              setState(() => _selectedYear = year),
                        ),
                      ),
                      if (rows.isEmpty)
                        const _HistoryMessage(
                          message: 'No rent records match this filter.',
                        )
                      else
                        for (final row in rows)
                          _RentHistoryCard(
                            row: row,
                            onTap: row.bill == null
                                ? null
                                : () => Navigator.of(context).push<void>(
                                    MaterialPageRoute<void>(
                                      builder: (_) => TenantBillDetailsScreen(
                                        bill: row.bill!,
                                        billingRepository:
                                            widget.billingRepository,
                                      ),
                                    ),
                                  ),
                            onDownload:
                                row.status == 'verified' || row.status == 'paid'
                                ? () => _downloadReceipt(row)
                                : null,
                          ),
                    ],
                  );
                },
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _filterChips(ThemeData theme) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: [
        for (final filter in _RentHistoryFilter.values)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              label: Text(switch (filter) {
                _RentHistoryFilter.all => 'All',
                _RentHistoryFilter.settled => 'Settled',
                _RentHistoryFilter.pending => 'Pending',
                _RentHistoryFilter.rejected => 'Rejected',
              }),
              selected: _filter == filter,
              onSelected: (_) => setState(() => _filter = filter),
              selectedColor: theme.colorScheme.primaryContainer,
            ),
          ),
      ],
    ),
  );

  bool _matchesFilter(_RentHistoryRow row) => switch (_filter) {
    _RentHistoryFilter.all => true,
    _RentHistoryFilter.settled =>
      row.status == 'verified' || row.status == 'paid',
    _RentHistoryFilter.pending =>
      row.status == 'pending_verification' ||
          row.status == 'finalized' ||
          row.status == 'due' ||
          row.status == 'overdue',
    _RentHistoryFilter.rejected => row.status == 'rejected',
  };
}

class _RentHistoryRow {
  const _RentHistoryRow({
    required this.billingMonth,
    required this.amountPaise,
    required this.status,
    required this.dateLabel,
    required this.transactionRef,
    this.rejectionReason,
    this.bill,
  });

  final String billingMonth;
  final int amountPaise;
  final String status;
  final String dateLabel;
  final String transactionRef;
  final String? rejectionReason;
  final TenantRentBill? bill;

  String get statusLabel => switch (status) {
    'verified' || 'paid' => 'Settled',
    'pending_verification' => 'In review',
    'rejected' => 'Rejected',
    'overdue' => 'Overdue',
    _ => 'Due',
  };
}

List<_RentHistoryRow> _historyRows(
  List<TenantRentBill> bills,
  List<TenantPaymentHistoryEntry> payments,
) {
  final billsById = {for (final bill in bills) bill.id: bill};
  final rows = <_RentHistoryRow>[
    for (final payment in payments)
      _RentHistoryRow(
        billingMonth: payment.billingMonth,
        amountPaise: payment.amountPaise,
        status: payment.status,
        dateLabel: _formatDate(payment.paymentDate),
        transactionRef: payment.transactionRef,
        rejectionReason: payment.rejectionReason,
        bill: billsById[payment.rentChargeId],
      ),
  ];
  final billsWithAttempts = payments
      .map((payment) => payment.rentChargeId)
      .toSet();
  for (final bill in bills) {
    if (billsWithAttempts.contains(bill.id) ||
        bill.status == 'payment_pending' ||
        bill.status == 'paid') {
      continue;
    }
    rows.add(
      _RentHistoryRow(
        billingMonth: bill.billingMonth,
        amountPaise: bill.total,
        status: bill.status,
        dateLabel: 'Due ${_formatDate(bill.dueDate)}',
        transactionRef: '',
        bill: bill,
      ),
    );
  }
  rows.sort((a, b) => b.billingMonth.compareTo(a.billingMonth));
  return rows;
}

class _RentHistoryCard extends StatelessWidget {
  const _RentHistoryCard({
    required this.row,
    required this.onTap,
    this.onDownload,
  });

  final _RentHistoryRow row;
  final VoidCallback? onTap;
  final VoidCallback? onDownload;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rejected = row.status == 'rejected';
    final color = rejected
        ? theme.colorScheme.error
        : row.status == 'verified' || row.status == 'paid'
        ? theme.colorScheme.secondary
        : theme.colorScheme.primary;
    return Card(
      key: Key('tenant-rent-history-${row.billingMonth}-${row.status}'),
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        onTap: onTap,
        title: Text(_monthLabel(row.billingMonth)),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            [
              row.dateLabel,
              if (row.transactionRef.isNotEmpty) 'UTR ${row.transactionRef}',
              if (row.rejectionReason?.isNotEmpty == true) row.rejectionReason!,
            ].join(' · '),
            style: TextStyle(color: rejected ? color : null),
          ),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  formatIndianRupeesFromPaise(row.amountPaise),
                  style: theme.textTheme.labelLarge,
                ),
                const SizedBox(height: 4),
                Text(
                  row.statusLabel,
                  style: theme.textTheme.labelSmall?.copyWith(color: color),
                ),
              ],
            ),
            if (onDownload != null)
              IconButton(
                key: Key('tenant-rent-receipt-${row.billingMonth}'),
                tooltip: 'Download receipt (PDF)',
                onPressed: onDownload,
                icon: const Icon(Icons.download_outlined),
              ),
          ],
        ),
      ),
    );
  }
}

class _LeaseFact extends StatelessWidget {
  const _LeaseFact({
    required this.label,
    required this.value,
    this.emphasized = false,
  });

  final String label;
  final String value;
  final bool emphasized;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 140,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: Theme.of(context).textTheme.labelSmall
              ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
        Text(
          value,
          style: emphasized
              ? Theme.of(context).textTheme.titleLarge
                    ?.copyWith(color: Theme.of(context).colorScheme.primary)
              : Theme.of(context).textTheme.bodyLarge,
        ),
      ],
    ),
  );
}

class _SecurityDepositSummary extends StatelessWidget {
  const _SecurityDepositSummary({required this.deposit, required this.error});

  final SecurityDepositSummary? deposit;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final current = deposit;
    if (error != null) {
      return Text(
        'Could not load security deposit: $error',
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.error,
        ),
      );
    }
    if (current == null) {
      return Text(
        'Security deposit details are not available.',
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      );
    }
    final status = switch (current.status) {
      'received' => 'Paid',
      'partially_received' => 'Partially paid',
      'pending_verification' => 'In review',
      'not_required' => 'Not required',
      _ => 'Due',
    };
    return Container(
      key: const Key('tenant-my-rent-security-deposit'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Security deposit', style: theme.textTheme.labelMedium),
                const SizedBox(height: 4),
                Text(
                  '${formatIndianRupeesFromPaise(current.amountVerifiedPaise)} '
                  'of ${formatIndianRupeesFromPaise(current.amountRequiredPaise)}',
                  style: theme.textTheme.bodyMedium,
                ),
              ],
            ),
          ),
          Chip(label: Text(status), visualDensity: VisualDensity.compact),
        ],
      ),
    );
  }
}

class _HistoryMessage extends StatelessWidget {
  const _HistoryMessage({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(24),
    child: Center(child: Text(message, textAlign: TextAlign.center)),
  );
}

String _monthLabel(String value) {
  final parts = value.split('-');
  final year = int.tryParse(parts.first);
  final month = parts.length == 2 ? int.tryParse(parts.last) : null;
  if (year == null || month == null || month < 1 || month > 12) return value;
  const names = [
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
  return '${names[month - 1]} $year';
}

String _formatDate(String value) {
  final date = DateTime.tryParse(value);
  if (date == null) return value;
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
  return '${date.day.toString().padLeft(2, '0')} '
      '${months[date.month - 1]} ${date.year}';
}

String _ordinal(int day) {
  final suffix = day % 100 >= 11 && day % 100 <= 13
      ? 'th'
      : switch (day % 10) {
          1 => 'st',
          2 => 'nd',
          3 => 'rd',
          _ => 'th',
        };
  return '$day$suffix';
}
