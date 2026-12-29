import 'dart:typed_data';

import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:url_launcher/url_launcher.dart';

import '../../design_system/rently_currency.dart';
import '../offerently_dashboard_design.dart';
import '../../services/security_deposit_repository.dart';
import '../../services/tenant_billing_repository.dart';
import '../../services/tenant_payment_history_repository.dart';
import 'tenant_billing_screen.dart';
import 'tenant_bill_receipt_screen.dart';

class TenantMyRentScreen extends StatefulWidget {
  const TenantMyRentScreen({
    required this.propertyName,
    required this.unitLabel,
    required this.address,
    required this.joiningDate,
    required this.monthlyRentPaise,
    required this.rentDueDay,
    required this.landlordName,
    this.tenantName = '',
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
  final String tenantName;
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

  void _openReceipt(_RentHistoryRow row) {
    final payment = row.payment;
    if (payment == null) return;
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => TenantBillReceiptScreen(
          payment: payment,
          bill: row.bill,
          propertyName: widget.propertyName,
          unitLabel: widget.unitLabel,
          address: widget.address,
          tenantName: widget.tenantName,
          landlordName: widget.landlordName,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: OfferentlyDashboardColors.background,
      appBar: AppBar(
        backgroundColor: OfferentlyDashboardColors.surfaceLow,
        titleSpacing: 20,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'My Rent',
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: OfferentlyDashboardColors.primary,
              ),
            ),
            const SizedBox(width: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: OfferentlyDashboardColors.successBackground,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                'Rently',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: OfferentlyDashboardColors.successText,
                ),
              ),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: OutlinedButton.icon(
              key: const Key('tenant-rent-history-download'),
              onPressed: _downloadFullHistory,
              icon: const Icon(Icons.download_outlined, size: 18),
              label: const Text('Export PDF'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 40),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                foregroundColor: OfferentlyDashboardColors.primary,
                side: BorderSide(
                  color: OfferentlyDashboardColors.primary.withValues(
                    alpha: 0.3,
                  ),
                ),
                shape: const StadiumBorder(),
                textStyle: theme.textTheme.labelMedium,
              ),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: OfferentlyDashboardColors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: OfferentlyDashboardColors.outlineVariant.withValues(
                  alpha: 0.4,
                ),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${widget.propertyName} · ${widget.unitLabel}',
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: OfferentlyDashboardColors.text,
                  ),
                ),
                if (widget.address.trim().isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.location_on_outlined,
                        size: 16,
                        color: OfferentlyDashboardColors.muted,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          widget.address,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: OfferentlyDashboardColors.muted,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 18),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: OfferentlyDashboardColors.surfaceLow,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: _LeaseFact(
                              label: 'Start date',
                              value: _formatDate(widget.joiningDate),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: _LeaseFact(
                              label: 'Monthly rent',
                              value: widget.monthlyRentPaise == null
                                  ? 'Not available'
                                  : formatIndianRupeesFromPaise(
                                      widget.monthlyRentPaise!,
                                    ),
                              emphasized: true,
                            ),
                          ),
                        ],
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        child: Divider(
                          height: 1,
                          color: OfferentlyDashboardColors.outlineVariant
                              .withValues(alpha: 0.4),
                        ),
                      ),
                      _SecurityDepositSummary(
                        deposit: widget.securityDeposit,
                        error: widget.securityDepositError,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: OfferentlyDashboardColors.surfaceLow.withValues(
                      alpha: 0.6,
                    ),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.calendar_today_outlined,
                        size: 17,
                        color: OfferentlyDashboardColors.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          widget.rentDueDay == null
                              ? 'Monthly rent due date is not set'
                              : 'Rent due on the '
                                    '${_ordinal(widget.rentDueDay!)} of each '
                                    'month',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: OfferentlyDashboardColors.muted,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Divider(
                    height: 1,
                    color: OfferentlyDashboardColors.outlineVariant.withValues(
                      alpha: 0.4,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Landlord',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: OfferentlyDashboardColors.muted,
                            ),
                          ),
                          Text(
                            widget.landlordName,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: OfferentlyDashboardColors.text,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      key: const Key('tenant-my-rent-call-landlord'),
                      onPressed: widget.landlordPhone.trim().isEmpty
                          ? null
                          : () => _contactLandlord(whatsapp: false),
                      icon: const Icon(Icons.call_outlined, size: 16),
                      label: const Text('Call'),
                      style: _contactButtonStyle(theme),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      key: const Key('tenant-my-rent-whatsapp-landlord'),
                      onPressed: widget.landlordPhone.trim().isEmpty
                          ? null
                          : () => _contactLandlord(whatsapp: true),
                      icon: const Icon(Icons.chat_outlined, size: 16),
                      label: const Text('WhatsApp'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 40),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        backgroundColor:
                            OfferentlyDashboardColors.primaryContainer,
                        foregroundColor: Colors.white,
                        shape: const StadiumBorder(),
                        textStyle: theme.textTheme.labelMedium,
                      ),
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
                      color: OfferentlyDashboardColors.muted,
                    ),
                  ),
              ],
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
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          _yearSelector(
                            theme,
                            years: years,
                            selectedYear: selectedYear,
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      _filterChips(theme),
                      const SizedBox(height: 12),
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
                            onReceipt:
                                row.status == 'verified' || row.status == 'paid'
                                ? () => _openReceipt(row)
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
              label: Text(
                switch (filter) {
                  _RentHistoryFilter.all => 'All',
                  _RentHistoryFilter.settled => 'Settled',
                  _RentHistoryFilter.pending => 'Pending',
                  _RentHistoryFilter.rejected => 'Rejected',
                },
                style: theme.textTheme.bodySmall?.copyWith(
                  color: _filter == filter
                      ? Colors.white
                      : OfferentlyDashboardColors.muted,
                  fontWeight: FontWeight.w600,
                ),
              ),
              selected: _filter == filter,
              onSelected: (_) => setState(() => _filter = filter),
              showCheckmark: false,
              selectedColor: OfferentlyDashboardColors.primaryContainer,
              backgroundColor: OfferentlyDashboardColors.surface,
              side: BorderSide(
                color: _filter == filter
                    ? Colors.transparent
                    : OfferentlyDashboardColors.outlineVariant.withValues(
                        alpha: 0.6,
                      ),
              ),
              shape: const StadiumBorder(),
              visualDensity: VisualDensity.compact,
            ),
          ),
      ],
    ),
  );

  Widget _yearSelector(
    ThemeData theme, {
    required List<int> years,
    required int? selectedYear,
  }) => Container(
    height: 40,
    padding: const EdgeInsets.symmetric(horizontal: 12),
    decoration: BoxDecoration(
      color: OfferentlyDashboardColors.surface,
      borderRadius: BorderRadius.circular(24),
      border: Border.all(
        color: OfferentlyDashboardColors.outlineVariant.withValues(alpha: 0.6),
      ),
    ),
    child: DropdownButtonHideUnderline(
      child: DropdownButton<int?>(
        key: const Key('tenant-rent-history-year'),
        value: selectedYear,
        icon: const Icon(Icons.expand_more, size: 20),
        style: theme.textTheme.labelMedium?.copyWith(
          color: OfferentlyDashboardColors.text,
        ),
        items: [
          const DropdownMenuItem<int?>(value: null, child: Text('All years')),
          for (final year in years)
            DropdownMenuItem<int?>(value: year, child: Text('$year')),
        ],
        onChanged: (year) => setState(() => _selectedYear = year),
      ),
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
    this.payment,
    this.rejectionReason,
    this.bill,
  });

  final String billingMonth;
  final int amountPaise;
  final String status;
  final String dateLabel;
  final String transactionRef;
  final TenantPaymentHistoryEntry? payment;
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
        payment: payment,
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
    this.onReceipt,
  });

  final _RentHistoryRow row;
  final VoidCallback? onTap;
  final VoidCallback? onReceipt;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rejected = row.status == 'rejected';
    final statusStyle = _rentStatusStyle(row.status);
    return Card(
      key: Key('tenant-rent-history-${row.billingMonth}-${row.status}'),
      margin: const EdgeInsets.only(bottom: 10),
      color: OfferentlyDashboardColors.surface,
      elevation: 1,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: OfferentlyDashboardColors.outlineVariant.withValues(
            alpha: 0.4,
          ),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _monthLabel(row.billingMonth),
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: OfferentlyDashboardColors.text,
                          ),
                        ),
                        const SizedBox(height: 4),
                        if (rejected &&
                            row.rejectionReason?.isNotEmpty == true) ...[
                          Text(
                            row.rejectionReason!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: statusStyle.foreground,
                            ),
                          ),
                          const SizedBox(height: 2),
                        ],
                        Text(
                          [
                            if (rejected &&
                                row.rejectionReason?.isNotEmpty == true)
                              row.dateLabel,
                            if (!rejected ||
                                row.rejectionReason?.isNotEmpty != true)
                              row.dateLabel,
                            if (row.transactionRef.isNotEmpty)
                              'UTR ${row.transactionRef}',
                          ].join(' · '),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: OfferentlyDashboardColors.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        formatIndianRupeesFromPaise(row.amountPaise),
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: OfferentlyDashboardColors.text,
                        ),
                      ),
                      const SizedBox(height: 6),
                      _RentStatusBadge(
                        label: row.statusLabel,
                        style: statusStyle,
                      ),
                      if (onTap != null) ...[
                        const SizedBox(height: 4),
                        Icon(
                          Icons.chevron_right,
                          size: 20,
                          color: OfferentlyDashboardColors.muted,
                        ),
                      ],
                    ],
                  ),
                ],
              ),
              if (onReceipt != null) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 12, bottom: 10),
                  child: Divider(
                    height: 1,
                    color: OfferentlyDashboardColors.outlineVariant.withValues(
                      alpha: 0.4,
                    ),
                  ),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: OutlinedButton.icon(
                    key: Key('tenant-rent-receipt-${row.billingMonth}'),
                    onPressed: onReceipt,
                    icon: const Icon(Icons.receipt_long_outlined, size: 17),
                    label: const Text('View receipt'),
                    style: _contactButtonStyle(theme),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _RentStatusStyle {
  const _RentStatusStyle(this.background, this.foreground, this.dot);

  final Color background;
  final Color foreground;
  final Color dot;
}

_RentStatusStyle _rentStatusStyle(String status) => switch (status) {
  'verified' || 'paid' => const _RentStatusStyle(
    OfferentlyDashboardColors.successBackground,
    OfferentlyDashboardColors.successText,
    OfferentlyDashboardColors.success,
  ),
  'pending_verification' => const _RentStatusStyle(
    OfferentlyDashboardColors.warningBackground,
    OfferentlyDashboardColors.warningText,
    OfferentlyDashboardColors.warning,
  ),
  'rejected' || 'overdue' => const _RentStatusStyle(
    OfferentlyDashboardColors.errorBackground,
    OfferentlyDashboardColors.errorText,
    OfferentlyDashboardColors.error,
  ),
  _ => const _RentStatusStyle(
    OfferentlyDashboardColors.surfaceLow,
    OfferentlyDashboardColors.muted,
    OfferentlyDashboardColors.secondary,
  ),
};

class _RentStatusBadge extends StatelessWidget {
  const _RentStatusBadge({required this.label, required this.style});

  final String label;
  final _RentStatusStyle style;

  @override
  Widget build(BuildContext context) => Container(
    height: 26,
    padding: const EdgeInsets.symmetric(horizontal: 11),
    decoration: BoxDecoration(
      color: style.background,
      borderRadius: BorderRadius.circular(24),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: style.dot, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: Theme.of(context).textTheme.labelSmall
              ?.copyWith(color: style.foreground, fontWeight: FontWeight.w600),
        ),
      ],
    ),
  );
}

ButtonStyle _contactButtonStyle(ThemeData theme) => OutlinedButton.styleFrom(
  minimumSize: const Size(0, 40),
  padding: const EdgeInsets.symmetric(horizontal: 11),
  foregroundColor: OfferentlyDashboardColors.primary,
  side: BorderSide(
    color: OfferentlyDashboardColors.primary.withValues(alpha: 0.3),
  ),
  shape: const StadiumBorder(),
  textStyle: theme.textTheme.labelMedium,
);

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
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: OfferentlyDashboardColors.muted,
          fontWeight: FontWeight.w500,
        ),
      ),
      Text(
        value,
        style: emphasized
            ? Theme.of(context).textTheme.titleLarge?.copyWith(
                color: OfferentlyDashboardColors.primary,
                fontWeight: FontWeight.w700,
              )
            : Theme.of(context).textTheme.bodyLarge?.copyWith(
                color: OfferentlyDashboardColors.text,
                fontWeight: FontWeight.w600,
              ),
      ),
    ],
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
    final (status, style) = switch (current.status) {
      'received' => ('Paid', _rentStatusStyle('paid')),
      'partially_received' => (
        'Partially paid',
        _rentStatusStyle('pending_verification'),
      ),
      'pending_verification' => (
        'In review',
        _rentStatusStyle('pending_verification'),
      ),
      'not_required' => ('Not required', _rentStatusStyle('paid')),
      _ => ('Due', _rentStatusStyle('due')),
    };
    return Container(
      key: const Key('tenant-my-rent-security-deposit'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: OfferentlyDashboardColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: OfferentlyDashboardColors.outlineVariant.withValues(
            alpha: 0.4,
          ),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: OfferentlyDashboardColors.surfaceLow,
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.lock_outline,
              color: OfferentlyDashboardColors.primary,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Security deposit',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: OfferentlyDashboardColors.muted,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${formatIndianRupeesFromPaise(current.amountVerifiedPaise)} '
                  'of ${formatIndianRupeesFromPaise(current.amountRequiredPaise)}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: OfferentlyDashboardColors.text,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          _RentStatusBadge(label: status, style: style),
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
