import 'dart:convert';
import 'dart:typed_data';

import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../design_system/rently_currency.dart';
import '../../services/billing_cycle_settings_repository.dart';
import '../../services/landlord_billing_ledger_repository.dart';
import '../../services/landlord_payment_review_repository.dart';
import '../../services/monthly_billing_repository.dart';
import '../../services/security_deposit_repository.dart';
import 'landlord_billing_cycle_settings_sheet.dart';
import 'landlord_payment_review_screen.dart';
import 'monthly_billing_screen.dart';

const _allLedgerFilter = '__all__';

typedef LedgerExportSaveAs = Future<String?> Function({
  required String name,
  required Uint8List bytes,
});

Future<String?> _saveLedgerCsvAs({
  required String name,
  required Uint8List bytes,
}) {
  return FileSaver.instance.saveAs(
    name: name,
    bytes: bytes,
    fileExtension: 'csv',
    mimeType: MimeType.csv,
    dialogTitle: 'Save CSV to your device',
  );
}

Future<String?> _saveLedgerPdfAs({
  required String name,
  required Uint8List bytes,
}) {
  return FileSaver.instance.saveAs(
    name: name,
    bytes: bytes,
    fileExtension: 'pdf',
    mimeType: MimeType.pdf,
    dialogTitle: 'Save PDF to your device',
  );
}

class LandlordBillingScreen extends StatefulWidget {
  const LandlordBillingScreen({
    required this.monthlyBillingRepository,
    this.ledgerRepository,
    this.settingsRepository,
    this.saveCsvAs,
    this.savePdfAs,
    this.initialDate,
    this.paymentReviewRepository,
    this.securityDepositRepository,
    this.initialTabIndex = 0,
    this.onTabChanged,
    super.key,
  }) : assert(initialTabIndex >= 0 && initialTabIndex < 4);

  final MonthlyBillingRepository monthlyBillingRepository;
  final LandlordBillingLedgerRepository? ledgerRepository;
  final BillingCycleSettingsRepository? settingsRepository;
  final LedgerExportSaveAs? saveCsvAs;
  final LedgerExportSaveAs? savePdfAs;
  final DateTime? initialDate;
  final LandlordPaymentReviewRepository? paymentReviewRepository;
  final SecurityDepositRepository? securityDepositRepository;
  final int initialTabIndex;
  final ValueChanged<int>? onTabChanged;

  @override
  State<LandlordBillingScreen> createState() => _LandlordBillingScreenState();
}

class _LandlordBillingScreenState extends State<LandlordBillingScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  late final LandlordBillingLedgerRepository _ledgerRepository =
      widget.ledgerRepository ?? FirebaseLandlordBillingLedgerRepository();
  late final BillingCycleSettingsRepository _settingsRepository =
      widget.settingsRepository ?? FirebaseBillingCycleSettingsRepository();
  late DateTime _selectedMonth;
  DateTimeRange? _customRange;
  late Future<BillingLedgerSnapshot> _snapshotFuture;
  String _propertyFilter = _allLedgerFilter;
  String _unitFilter = _allLedgerFilter;
  String _tenantFilter = _allLedgerFilter;
  String _typeFilter = _allLedgerFilter;
  String _statusFilter = _allLedgerFilter;
  bool _filtersExpanded = false;

  DateTime get _periodStart =>
      _customRange?.start ??
      DateTime(_selectedMonth.year, _selectedMonth.month);

  DateTime get _periodEnd =>
      _customRange?.end ??
      DateTime(_selectedMonth.year, _selectedMonth.month + 1, 0);

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 4,
      initialIndex: widget.initialTabIndex,
      vsync: this,
    )..addListener(_notifyTabChanged);
    final initialDate = widget.initialDate ?? DateTime.now();
    _selectedMonth = DateTime(initialDate.year, initialDate.month);
    _reload();
  }

  @override
  void didUpdateWidget(covariant LandlordBillingScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTabIndex != widget.initialTabIndex &&
        _tabController.index != widget.initialTabIndex) {
      _tabController.animateTo(widget.initialTabIndex);
    }
  }

  void _notifyTabChanged() {
    if (!_tabController.indexIsChanging) {
      widget.onTabChanged?.call(_tabController.index);
    }
  }

  @override
  void dispose() {
    _tabController.removeListener(_notifyTabChanged);
    _tabController.dispose();
    super.dispose();
  }

  void _reload() {
    _snapshotFuture = _ledgerRepository.load(
      startDate: _periodStart,
      endDate: _periodEnd,
    );
    if (mounted) setState(() {});
  }

  void _changeMonth(int offset) {
    setState(() {
      _customRange = null;
      _selectedMonth = DateTime(
        _selectedMonth.year,
        _selectedMonth.month + offset,
      );
      _resetInvalidFilters();
      _snapshotFuture = _ledgerRepository.load(
        startDate: _periodStart,
        endDate: _periodEnd,
      );
    });
  }

  void _resetInvalidFilters() {
    _propertyFilter = _allLedgerFilter;
    _unitFilter = _allLedgerFilter;
    _tenantFilter = _allLedgerFilter;
  }

  Future<void> _selectMonth() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _selectedMonth,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      helpText: 'Select billing month',
    );
    if (selected == null || !mounted) return;
    setState(() {
      _customRange = null;
      _selectedMonth = DateTime(selected.year, selected.month);
      _resetInvalidFilters();
      _snapshotFuture = _ledgerRepository.load(
        startDate: _periodStart,
        endDate: _periodEnd,
      );
    });
  }

  Future<void> _selectRange() async {
    final now = DateTime.now();
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year + 5),
      initialDateRange:
          _customRange ??
          DateTimeRange(
            start: DateTime(_selectedMonth.year, _selectedMonth.month),
            end: DateTime(_selectedMonth.year, _selectedMonth.month + 1, 0),
          ),
      helpText: 'Select ledger date range',
    );
    if (range == null || !mounted) return;
    setState(() {
      _customRange = DateTimeRange(
        start: DateTime(range.start.year, range.start.month, range.start.day),
        end: DateTime(range.end.year, range.end.month, range.end.day),
      );
      _resetInvalidFilters();
      _snapshotFuture = _ledgerRepository.load(
        startDate: _periodStart,
        endDate: _periodEnd,
      );
    });
  }

  Future<void> _showPeriodPicker() async {
    final mode = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.calendar_month),
              title: const Text('Choose month'),
              onTap: () => Navigator.pop(context, 'month'),
            ),
            ListTile(
              leading: const Icon(Icons.date_range),
              title: const Text('Choose date range'),
              onTap: () => Navigator.pop(context, 'range'),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (mode == 'month') await _selectMonth();
    if (mode == 'range') await _selectRange();
  }

  String get _periodLabel {
    if (_customRange != null) {
      return '${_dateLabel(_customRange!.start)} – '
          '${_dateLabel(_customRange!.end)}';
    }
    return '${_monthNames[_selectedMonth.month - 1]} ${_selectedMonth.year}';
  }

  Future<void> _openCycleSettings() async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) =>
          LandlordBillingCycleSettingsSheet(repository: _settingsRepository),
    );
    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Automatic billing schedule saved.')),
      );
    }
  }

  List<_LedgerRow> _buildRows(
    BillingLedgerSnapshot snapshot, {
    String? tenantOverride,
  }) {
    final leasesById = {for (final lease in snapshot.leases) lease.id: lease};
    final attemptsByCharge = <String, List<BillingLedgerPaymentAttempt>>{};
    for (final attempt in snapshot.paymentAttempts) {
      attemptsByCharge.putIfAbsent(attempt.rentChargeId, () => []).add(attempt);
    }
    for (final attempts in attemptsByCharge.values) {
      attempts.sort(
        (left, right) => left.submittedAt.compareTo(right.submittedAt),
      );
    }

    final rows = <_LedgerRow>[];
    if (_typeFilter != 'deposit') {
      for (final charge in snapshot.rentCharges) {
        final lease = leasesById[charge.leaseId];
        if (lease == null ||
            !_matchesLease(lease, tenantOverride: tenantOverride)) {
          continue;
        }
        if (!_matchesChargeType(charge)) continue;
        final attempts = attemptsByCharge[charge.id] ?? const [];
        final latestAttempt = attempts.isEmpty ? null : attempts.last;
        final status = _chargeStatus(charge, latestAttempt);
        if (_statusFilter != _allLedgerFilter && _statusFilter != status) {
          continue;
        }
        rows.add(
          _LedgerRow.rent(
            lease: lease,
            charge: charge,
            paymentAttempts: attempts,
            status: status,
          ),
        );
      }
    }
    if (_typeFilter == _allLedgerFilter || _typeFilter == 'deposit') {
      for (final attempt in snapshot.depositAttempts) {
        final lease = leasesById[attempt.leaseId];
        if (lease == null ||
            !_matchesLease(lease, tenantOverride: tenantOverride)) {
          continue;
        }
        final status = switch (attempt.status) {
          'verified' => 'settled',
          'pending_verification' => 'in_review',
          'rejected' => 'rejected',
          _ => 'unpaid',
        };
        if (_statusFilter != _allLedgerFilter && _statusFilter != status) {
          continue;
        }
        rows.add(
          _LedgerRow.deposit(lease: lease, attempt: attempt, status: status),
        );
      }
    }
    rows.sort((left, right) {
      final dateOrder = (right.date ?? DateTime(1)).compareTo(
        left.date ?? DateTime(1),
      );
      return dateOrder != 0 ? dateOrder : left.id.compareTo(right.id);
    });
    return rows;
  }

  bool _matchesLease(BillingLedgerLease lease, {String? tenantOverride}) =>
      (_propertyFilter == _allLedgerFilter ||
          lease.propertyId == _propertyFilter) &&
      (_unitFilter == _allLedgerFilter || lease.unitId == _unitFilter) &&
      ((tenantOverride ?? _tenantFilter) == _allLedgerFilter ||
          lease.tenantId == (tenantOverride ?? _tenantFilter));

  bool _matchesChargeType(BillingLedgerRentCharge charge) {
    if (_typeFilter == _allLedgerFilter) return true;
    return switch (_typeFilter) {
      'rent' => charge.lineItems.any((item) => item.type == 'rent'),
      'electricity' => charge.lineItems.any(
        (item) => item.type == 'electricity',
      ),
      'other' => charge.lineItems.any(
        (item) => item.type == 'other' || item.type == 'maintenance',
      ),
      _ => true,
    };
  }

  String _chargeStatus(
    BillingLedgerRentCharge charge,
    BillingLedgerPaymentAttempt? latestAttempt,
  ) {
    if (charge.status == 'paid') return 'settled';
    if (charge.status == 'payment_pending') return 'in_review';
    if (latestAttempt?.status == 'rejected') return 'rejected';
    if (charge.status == 'overdue') return 'overdue';
    if (charge.status == 'draft') return 'draft';
    return 'unpaid';
  }

  int _summaryAmount(BillingLedgerRentCharge charge) {
    if (_typeFilter == _allLedgerFilter) return charge.totalPaise;
    return charge.lineItems
        .where(
          (item) => switch (_typeFilter) {
            'rent' => item.type == 'rent',
            'electricity' => item.type == 'electricity',
            'other' => item.type == 'other' || item.type == 'maintenance',
            _ => false,
          },
        )
        .fold<int>(0, (total, item) => total + item.amountPaise);
  }

  Map<String, int> _summary(List<_LedgerRow> rows) {
    final result = <String, int>{
      'expected': 0,
      'collected': 0,
      'review': 0,
      'overdue': 0,
    };
    for (final row in rows) {
      final charge = row.rentCharge;
      if (charge == null || row.status == 'draft') continue;
      final amount = _summaryAmount(charge);
      result['expected'] = result['expected']! + amount;
      if (row.status == 'settled') {
        result['collected'] = result['collected']! + amount;
      } else if (row.status == 'in_review') {
        result['review'] = result['review']! + amount;
      } else if (row.status == 'overdue') {
        result['overdue'] = result['overdue']! + amount;
      }
    }
    return result;
  }

  Future<void> _sendReminder(_LedgerRow row) async {
    final charge = row.rentCharge;
    if (charge == null) return;
    try {
      final sent = await _ledgerRepository.sendReminder(charge.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            sent
                ? 'Reminder sent to ${row.lease.tenantName}.'
                : 'A reminder was sent less than 24 hours ago.',
          ),
        ),
      );
      _reload();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not send reminder: $error')),
      );
    }
  }

  Future<void> _showDetails(_LedgerRow row) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => _LedgerDetailSheet(row: row),
    );
  }

  List<_LedgerRow> _exportRows(
    BillingLedgerSnapshot snapshot, {
    String? tenantId,
  }) {
    final rows = _buildRows(snapshot, tenantOverride: tenantId);
    if (tenantId == null) return rows;

    final heldRows = snapshot.securityDeposits
        .where((deposit) => deposit.tenantId == tenantId)
        .where(
          (deposit) =>
              _propertyFilter == _allLedgerFilter ||
              deposit.propertyId == _propertyFilter,
        )
        .map((deposit) {
          final lease = snapshot.leases.firstWhere(
            (item) => item.id == deposit.leaseId,
            orElse: () => BillingLedgerLease(
              id: deposit.leaseId,
              tenantId: deposit.tenantId,
              propertyId: deposit.propertyId,
              unitId: deposit.unitId,
              tenantName: deposit.tenantName,
              propertyName: deposit.propertyName,
              roomNumber: deposit.roomNumber,
              status: 'ended',
            ),
          );
          return _LedgerRow.heldDeposit(lease, deposit.amountVerifiedPaise);
        });
    return [...rows, ...heldRows];
  }

  String _csvEscape(String value) => '"${value.replaceAll('"', '""')}"';

  String _csvForRows(List<_LedgerRow> rows) {
    final output = StringBuffer(
      'Date,Tenant,Property,Unit,Type,Billing month,Amount,Status,UTR,'
      'Confirmation date,Confirmed by,Rejection reason\r\n',
    );
    for (final row in rows) {
      final latestPayment = row.paymentAttempts.isEmpty
          ? null
          : row.paymentAttempts.last;
      final attempt = row.depositAttempt;
      final utr =
          latestPayment?.transactionRef ?? attempt?.transactionRef ?? '';
      final confirmedAt = latestPayment?.reviewedAt ?? attempt?.reviewedAt;
      final confirmedBy =
          latestPayment?.reviewedBy ?? attempt?.reviewedBy ?? '';
      final rejection =
          latestPayment?.rejectionReason ?? attempt?.rejectionReason ?? '';
      output.writeln(
        [
          row.date?.toIso8601String().substring(0, 10) ?? '',
          row.lease.tenantName,
          row.lease.propertyName,
          row.lease.roomNumber,
          row.typeLabel,
          row.rentCharge?.billingMonth ?? '',
          formatIndianRupeesFromPaise(row.amountPaise),
          _statusLabel(row.status),
          utr,
          confirmedAt?.toIso8601String().substring(0, 10) ?? '',
          confirmedBy,
          rejection,
        ].map(_csvEscape).join(','),
      );
    }
    return output.toString();
  }

  Future<void> _exportCsv(
    BillingLedgerSnapshot snapshot, {
    String? tenantId,
  }) async {
    final rows = _exportRows(snapshot, tenantId: tenantId);
    final name = tenantId == null ? 'rently-ledger' : 'tenant-statement';
    try {
      final savedPath = await (widget.saveCsvAs ?? _saveLedgerCsvAs)(
        name:
            '$name-${_periodStart.year}-'
            '${_periodStart.month.toString().padLeft(2, '0')}',
        bytes: Uint8List.fromList(utf8.encode(_csvForRows(rows))),
      );
      if (!mounted || savedPath == null || savedPath.isEmpty) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('CSV saved successfully.')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not export CSV: $error')));
    }
  }

  Future<void> _exportPdf(
    BillingLedgerSnapshot snapshot, {
    String? tenantId,
  }) async {
    final rows = _exportRows(snapshot, tenantId: tenantId);
    final name = tenantId == null ? 'rently-ledger' : 'tenant-statement';
    try {
      final document = pw.Document();
      document.addPage(
        pw.MultiPage(
          build: (context) => [
            pw.Text(
              tenantId == null ? 'Rently billing ledger' : 'Tenant statement',
              style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 8),
            pw.Text('Period: $_periodLabel'),
            pw.SizedBox(height: 16),
            pw.TableHelper.fromTextArray(
              headers: const [
                'Date',
                'Tenant',
                'Property / unit',
                'Type',
                'Amount',
                'Status',
                'UTR',
                'Confirmed',
              ],
              data: rows
                  .map((row) {
                    final latest = row.paymentAttempts.isEmpty
                        ? null
                        : row.paymentAttempts.last;
                    final depositAttempt = row.depositAttempt;
                    final confirmedAt =
                        latest?.reviewedAt ?? depositAttempt?.reviewedAt;
                    return [
                      row.date?.toIso8601String().substring(0, 10) ?? '',
                      row.lease.tenantName,
                      '${row.lease.propertyName} / ${row.lease.roomNumber}',
                      row.typeLabel,
                      formatIndianRupeesFromPaise(row.amountPaise),
                      _statusLabel(row.status),
                      latest?.transactionRef ??
                          depositAttempt?.transactionRef ??
                          '',
                      confirmedAt?.toIso8601String().substring(0, 10) ?? '',
                    ];
                  })
                  .toList(growable: false),
            ),
            pw.SizedBox(height: 10),
            pw.Text(
              'Payment references and confirmation dates are included where '
              'the source records contain them.',
              style: const pw.TextStyle(fontSize: 9),
            ),
          ],
        ),
      );
      final savedPath = await (widget.savePdfAs ?? _saveLedgerPdfAs)(
        name:
            '$name-${_periodStart.year}-'
            '${_periodStart.month.toString().padLeft(2, '0')}',
        bytes: await document.save(),
      );
      if (!mounted || savedPath == null || savedPath.isEmpty) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('PDF saved successfully.')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not export PDF: $error')));
    }
  }

  Widget _periodControls() {
    return Row(
      children: [
        if (_customRange == null)
          IconButton(
            tooltip: 'Previous month',
            onPressed: () => _changeMonth(-1),
            icon: const Icon(Icons.chevron_left),
          ),
        Expanded(
          child: TextButton.icon(
            key: const Key('billing-ledger-period-picker'),
            onPressed: _showPeriodPicker,
            icon: const Icon(Icons.calendar_month),
            label: Text(_periodLabel, maxLines: 1),
          ),
        ),
        if (_customRange == null)
          IconButton(
            tooltip: 'Next month',
            onPressed: () => _changeMonth(1),
            icon: const Icon(Icons.chevron_right),
          )
        else
          IconButton(
            tooltip: 'Clear date range',
            onPressed: () {
              setState(() {
                _customRange = null;
                _snapshotFuture = _ledgerRepository.load(
                  startDate: _periodStart,
                  endDate: _periodEnd,
                );
              });
            },
            icon: const Icon(Icons.close),
          ),
      ],
    );
  }

  Widget _filters(BillingLedgerSnapshot snapshot) {
    final leases = snapshot.leases;
    final properties = <String, String>{
      for (final lease in leases) lease.propertyId: lease.propertyName,
    };
    final matchingLeases = leases.where(
      (lease) =>
          _propertyFilter == _allLedgerFilter ||
          lease.propertyId == _propertyFilter,
    );
    final units = <String, String>{
      for (final lease in matchingLeases)
        lease.unitId: '${lease.roomNumber} · ${lease.propertyName}',
    };
    final tenants = <String, String>{
      for (final lease in matchingLeases)
        lease.tenantId: '${lease.tenantName} · ${lease.roomNumber}',
    };
    if (!properties.containsKey(_propertyFilter)) {
      _propertyFilter = _allLedgerFilter;
    }
    if (!units.containsKey(_unitFilter)) _unitFilter = _allLedgerFilter;
    if (!tenants.containsKey(_tenantFilter)) _tenantFilter = _allLedgerFilter;

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        _LedgerDropdown(
          key: const Key('billing-ledger-property-filter'),
          label: 'Property',
          value: _propertyFilter,
          options: {_allLedgerFilter: 'All properties', ...properties},
          onChanged: (value) => setState(() {
            _propertyFilter = value ?? _allLedgerFilter;
            _unitFilter = _allLedgerFilter;
            _tenantFilter = _allLedgerFilter;
          }),
        ),
        _LedgerDropdown(
          key: const Key('billing-ledger-unit-filter'),
          label: 'Unit',
          value: _unitFilter,
          options: {_allLedgerFilter: 'All units', ...units},
          onChanged: (value) =>
              setState(() => _unitFilter = value ?? _allLedgerFilter),
        ),
        _LedgerDropdown(
          key: const Key('billing-ledger-tenant-filter'),
          label: 'Tenant',
          value: _tenantFilter,
          options: {_allLedgerFilter: 'All tenants', ...tenants},
          onChanged: (value) =>
              setState(() => _tenantFilter = value ?? _allLedgerFilter),
        ),
        _LedgerDropdown(
          key: const Key('billing-ledger-type-filter'),
          label: 'Bill type',
          value: _typeFilter,
          options: const {
            _allLedgerFilter: 'All types',
            'rent': 'Rent',
            'deposit': 'Deposit',
            'electricity': 'Electricity',
            'other': 'Other',
          },
          onChanged: (value) =>
              setState(() => _typeFilter = value ?? _allLedgerFilter),
        ),
        _LedgerDropdown(
          key: const Key('billing-ledger-status-filter'),
          label: 'Status',
          value: _statusFilter,
          options: const {
            _allLedgerFilter: 'All statuses',
            'settled': 'Settled',
            'in_review': 'In review',
            'rejected': 'Rejected',
            'overdue': 'Overdue',
            'unpaid': 'Unpaid',
            'draft': 'Draft',
          },
          onChanged: (value) =>
              setState(() => _statusFilter = value ?? _allLedgerFilter),
        ),
      ],
    );
  }

  int get _activeFilterCount => [
    _propertyFilter,
    _unitFilter,
    _tenantFilter,
    _typeFilter,
    _statusFilter,
  ].where((value) => value != _allLedgerFilter).length;

  Widget _filterControls(BillingLedgerSnapshot snapshot) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                key: const Key('billing-ledger-toggle-filters'),
                onPressed: () =>
                    setState(() => _filtersExpanded = !_filtersExpanded),
                icon: const Icon(Icons.tune, size: 18),
                label: Text(
                  _activeFilterCount == 0
                      ? 'Filters'
                      : 'Filters ($_activeFilterCount)',
                ),
              ),
            ),
            if (_activeFilterCount > 0) ...[
              const SizedBox(width: 8),
              TextButton(
                key: const Key('billing-ledger-clear-filters'),
                onPressed: () => setState(() {
                  _resetInvalidFilters();
                  _typeFilter = _allLedgerFilter;
                  _statusFilter = _allLedgerFilter;
                }),
                child: const Text('Clear'),
              ),
            ],
          ],
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeInOut,
          alignment: Alignment.topCenter,
          child: _filtersExpanded
              ? Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 220),
                    child: SingleChildScrollView(child: _filters(snapshot)),
                  ),
                )
              : const SizedBox.shrink(),
        ),
        if (_activeFilterCount > 0 && !_filtersExpanded)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Wrap(
                spacing: 6,
                children: [
                  if (_propertyFilter != _allLedgerFilter)
                    _activeFilterChip('Property', _propertyFilter, () {
                      setState(() {
                        _propertyFilter = _allLedgerFilter;
                        _unitFilter = _allLedgerFilter;
                        _tenantFilter = _allLedgerFilter;
                      });
                    }),
                  if (_unitFilter != _allLedgerFilter)
                    _activeFilterChip('Unit', _unitFilter, () {
                      setState(() => _unitFilter = _allLedgerFilter);
                    }),
                  if (_tenantFilter != _allLedgerFilter)
                    _activeFilterChip('Tenant', _tenantFilter, () {
                      setState(() => _tenantFilter = _allLedgerFilter);
                    }),
                  if (_typeFilter != _allLedgerFilter)
                    _activeFilterChip('Type', _typeFilter, () {
                      setState(() => _typeFilter = _allLedgerFilter);
                    }),
                  if (_statusFilter != _allLedgerFilter)
                    _activeFilterChip('Status', _statusFilter, () {
                      setState(() => _statusFilter = _allLedgerFilter);
                    }),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _activeFilterChip(String label, String value, VoidCallback onDeleted) {
    final visibleValue = switch (value) {
      'in_review' => 'In review',
      'settled' => 'Settled',
      'overdue' => 'Overdue',
      'rejected' => 'Rejected',
      'unpaid' => 'Unpaid',
      'electricity' => 'Electricity',
      'other' => 'Other',
      'deposit' => 'Deposit',
      'rent' => 'Rent',
      _ => value,
    };
    return InputChip(
      label: Text('$label: $visibleValue'),
      onDeleted: onDeleted,
      visualDensity: VisualDensity.compact,
    );
  }

  Widget _summaryCards(Map<String, int> summary) {
    final items = [
      ('Expected', summary['expected']!, Icons.receipt_long_outlined),
      ('Collected', summary['collected']!, Icons.check_circle_outline),
      ('Pending review', summary['review']!, Icons.hourglass_bottom),
      ('Overdue', summary['overdue']!, Icons.warning_amber_outlined),
    ];
    return SizedBox(
      height: 94,
      child: ListView.separated(
        key: const Key('billing-ledger-summary-cards'),
        scrollDirection: Axis.horizontal,
        itemCount: items.length,
        separatorBuilder: (context, index) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final item = items[index];
          return SizedBox(
            width: 156,
            child: Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      children: [
                        Icon(item.$3, size: 18),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            item.$1,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.labelLarge,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      formatIndianRupeesFromPaise(item.$2),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _ledgerList(List<_LedgerRow> rows) {
    if (rows.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('No bills or deposit payments match these filters.'),
        ),
      );
    }
    final groups = <String, List<_LedgerRow>>{};
    for (final row in rows) {
      final date = row.date;
      final month = date == null
          ? 'undated'
          : '${date.year.toString().padLeft(4, '0')}-'
                '${date.month.toString().padLeft(2, '0')}';
      groups.putIfAbsent(month, () => []).add(row);
    }
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        for (final group in groups.entries) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
            child: Text(
              group.key == 'undated'
                  ? 'Balance snapshot'
                  : _monthLabelForKey(group.key),
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          for (final row in group.value)
            _LedgerRowCard(
              row: row,
              onTap: () => _showDetails(row),
              onSendReminder: row.status == 'overdue'
                  ? () => _sendReminder(row)
                  : null,
            ),
        ],
      ],
    );
  }

  Widget _buildLedger(BillingLedgerSnapshot snapshot) {
    final rows = _buildRows(snapshot);
    final summary = _summary(rows);
    return Column(
      children: [
        _periodControls(),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: _filterControls(snapshot),
        ),
        const SizedBox(height: 6),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: _summaryCards(summary),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '${rows.length} ${rows.length == 1 ? 'record' : 'records'}',
                  key: const Key('billing-ledger-record-count'),
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ),
              IconButton(
                key: const Key('billing-ledger-export-csv'),
                tooltip: 'Download CSV',
                onPressed: () => _exportCsv(snapshot),
                icon: const Icon(Icons.table_view_outlined),
              ),
              IconButton(
                key: const Key('billing-ledger-export-pdf'),
                tooltip: 'Download PDF',
                onPressed: () => _exportPdf(snapshot),
                icon: const Icon(Icons.picture_as_pdf_outlined),
              ),
              if (_tenantFilter != _allLedgerFilter)
                PopupMenuButton<String>(
                  key: const Key('billing-ledger-tenant-statement-menu'),
                  tooltip: 'Tenant statement',
                  onSelected: (format) {
                    if (format == 'csv') {
                      _exportCsv(snapshot, tenantId: _tenantFilter);
                    } else {
                      _exportPdf(snapshot, tenantId: _tenantFilter);
                    }
                  },
                  itemBuilder: (context) => const [
                    PopupMenuItem(
                      value: 'csv',
                      child: Text('Download tenant statement CSV'),
                    ),
                    PopupMenuItem(
                      value: 'pdf',
                      child: Text('Download tenant statement PDF'),
                    ),
                  ],
                  icon: const Icon(Icons.person_outline),
                ),
            ],
          ),
        ),
        Expanded(child: _ledgerList(rows)),
      ],
    );
  }

  Widget _buildDeposits(BillingLedgerSnapshot snapshot) {
    final leasesById = {for (final lease in snapshot.leases) lease.id: lease};
    final deposits = snapshot.securityDeposits
        .where((deposit) {
          final lease = leasesById[deposit.leaseId];
          return lease != null && _matchesLease(lease);
        })
        .toList(growable: false);
    final heldPaise = deposits.fold<int>(
      0,
      (sum, deposit) => sum + deposit.amountVerifiedPaise,
    );
    final attempts = snapshot.depositAttempts
        .where((attempt) {
          final lease = leasesById[attempt.leaseId];
          return lease != null && _matchesLease(lease);
        })
        .toList(growable: false);

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _DepositMetric(
              label: 'Held',
              amountPaise: heldPaise,
              key: const Key('billing-deposits-held'),
            ),
            const _DepositMetric(
              label: 'Refunded',
              amountPaise: 0,
              key: Key('billing-deposits-refunded'),
            ),
            const _DepositMetric(
              label: 'Deducted',
              amountPaise: 0,
              key: Key('billing-deposits-deducted'),
            ),
          ],
        ),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 10),
          child: Text(
            'Refunds and deductions will appear here when move-out '
            'settlement is added. No deposit settlement amounts are inferred.',
          ),
        ),
        if (deposits.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Text('No held deposits match these filters.'),
          ),
        for (final deposit in deposits)
          if (leasesById[deposit.leaseId] case final lease?)
            Card(
              child: ListTile(
                leading: const Icon(Icons.savings_outlined),
                title: Text(lease.tenantName),
                subtitle: Text(
                  '${lease.propertyName} · ${lease.roomNumber} · '
                  '${deposit.status}',
                ),
                trailing: Text(
                  formatIndianRupeesFromPaise(deposit.amountVerifiedPaise),
                ),
              ),
            ),
        if (attempts.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 16, bottom: 4),
            child: Text(
              'Installment history',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
        for (final attempt in attempts.reversed)
          if (leasesById[attempt.leaseId] case final lease?)
            Card(
              child: ListTile(
                onTap: () => _showDetails(
                  _LedgerRow.deposit(
                    lease: lease,
                    attempt: attempt,
                    status: switch (attempt.status) {
                      'verified' => 'settled',
                      'pending_verification' => 'in_review',
                      'rejected' => 'rejected',
                      _ => 'unpaid',
                    },
                  ),
                ),
                leading: const Icon(Icons.receipt_long_outlined),
                title: Text(
                  '${lease.tenantName} · '
                  '${formatIndianRupeesFromPaise(attempt.amountPaise)}',
                ),
                subtitle: Text(
                  '${lease.propertyName} · ${lease.roomNumber} · '
                  '${_dateLabel(attempt.submittedAt)} · '
                  '${_statusLabel(switch (attempt.status) {
                    'verified' => 'settled',
                    'pending_verification' => 'in_review',
                    'rejected' => 'rejected',
                    _ => 'unpaid',
                  })}',
                ),
              ),
            ),
      ],
    );
  }

  Widget _buildLedgerTab() {
    return FutureBuilder<BillingLedgerSnapshot>(
      future: _snapshotFuture,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Could not load the billing ledger.'),
                  const SizedBox(height: 8),
                  Text(snapshot.error.toString(), textAlign: TextAlign.center),
                  TextButton(
                    key: const Key('billing-ledger-retry'),
                    onPressed: _reload,
                    child: const Text('Retry'),
                  ),
                ],
              ),
            ),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        return _buildLedger(snapshot.data!);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Billing',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              OutlinedButton.icon(
                key: const Key('billing-create-bill'),
                onPressed: () => _tabController.animateTo(1),
                icon: const Icon(Icons.add),
                label: const Text('Create bill'),
              ),
              IconButton(
                key: const Key('billing-cycle-settings'),
                tooltip: 'Billing cycle settings',
                onPressed: _openCycleSettings,
                icon: const Icon(Icons.settings_outlined),
              ),
            ],
          ),
        ),
        TabBar(
          controller: _tabController,
          tabs: const [
            Tab(text: 'Ledger'),
            Tab(text: 'Bills'),
            Tab(text: 'Deposits'),
            Tab(text: 'Reviews'),
          ],
        ),
        Expanded(
          child: TabBarView(
            controller: _tabController,
            children: [
              _buildLedgerTab(),
              MonthlyBillingScreen(repository: widget.monthlyBillingRepository),
              FutureBuilder<BillingLedgerSnapshot>(
                future: _snapshotFuture,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return Center(
                      child: Text('Could not load deposits: ${snapshot.error}'),
                    );
                  }
                  if (!snapshot.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  return _buildDeposits(snapshot.data!);
                },
              ),
              if (widget.paymentReviewRepository != null &&
                  widget.securityDepositRepository != null)
                LandlordPaymentReviewScreen(
                  repository: widget.paymentReviewRepository!,
                  securityDepositRepository: widget.securityDepositRepository!,
                )
              else
                const Center(child: Text('Payment review is not configured.')),
            ],
          ),
        ),
      ],
    );
  }
}

class _LedgerRow {
  const _LedgerRow._({
    required this.id,
    required this.lease,
    required this.amountPaise,
    required this.status,
    required this.date,
    required this.typeLabel,
    this.rentCharge,
    this.paymentAttempts = const [],
    this.depositAttempt,
  });

  factory _LedgerRow.rent({
    required BillingLedgerLease lease,
    required BillingLedgerRentCharge charge,
    required List<BillingLedgerPaymentAttempt> paymentAttempts,
    required String status,
  }) => _LedgerRow._(
    id: 'rent:${charge.id}',
    lease: lease,
    rentCharge: charge,
    paymentAttempts: paymentAttempts,
    amountPaise: charge.totalPaise,
    status: status,
    date: DateTime.parse(charge.dueDate),
    typeLabel: _rentTypeLabel(charge),
  );

  factory _LedgerRow.deposit({
    required BillingLedgerLease lease,
    required SecurityDepositAttempt attempt,
    required String status,
  }) => _LedgerRow._(
    id: 'deposit:${attempt.id}',
    lease: lease,
    depositAttempt: attempt,
    amountPaise: attempt.amountPaise,
    status: status,
    date: attempt.submittedAt,
    typeLabel: 'Deposit installment',
  );

  factory _LedgerRow.heldDeposit(BillingLedgerLease lease, int amountPaise) =>
      _LedgerRow._(
        id: 'held:${lease.id}',
        lease: lease,
        amountPaise: amountPaise,
        status: 'settled',
        date: null,
        typeLabel: 'Deposit held',
      );

  final String id;
  final BillingLedgerLease lease;
  final int amountPaise;
  final String status;
  final DateTime? date;
  final String typeLabel;
  final BillingLedgerRentCharge? rentCharge;
  final List<BillingLedgerPaymentAttempt> paymentAttempts;
  final SecurityDepositAttempt? depositAttempt;
}

class _LedgerDropdown extends StatelessWidget {
  const _LedgerDropdown({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    super.key,
  });

  final String label;
  final String value;
  final Map<String, String> options;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 168,
    child: DropdownButtonFormField<String>(
      key: key,
      initialValue: options.containsKey(value) ? value : _allLedgerFilter,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [
        for (final option in options.entries)
          DropdownMenuItem(value: option.key, child: Text(option.value)),
      ],
      onChanged: onChanged,
    ),
  );
}

class _LedgerRowCard extends StatelessWidget {
  const _LedgerRowCard({
    required this.row,
    required this.onTap,
    this.onSendReminder,
  });

  final _LedgerRow row;
  final VoidCallback onTap;
  final VoidCallback? onSendReminder;

  @override
  Widget build(BuildContext context) {
    final latestAttempt = row.paymentAttempts.isEmpty
        ? null
        : row.paymentAttempts.last;
    final secondary = row.rentCharge == null
        ? '${row.lease.propertyName} · ${row.lease.roomNumber} · '
              '${row.date == null ? 'Current balance' : _dateLabel(row.date!)}'
        : '${row.lease.propertyName} · ${row.lease.roomNumber} · '
              '${row.rentCharge!.billingMonth} · due '
              '${row.rentCharge!.dueDate}';
    return Card(
      key: Key('billing-ledger-row-${row.id}'),
      child: ListTile(
        onTap: onTap,
        title: Text(row.lease.tenantName),
        subtitle: Text(
          '$secondary\n${row.typeLabel}'
          '${latestAttempt?.transactionRef == null ? '' : ' · UTR ${latestAttempt!.transactionRef}'}',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        isThreeLine: true,
        trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(formatIndianRupeesFromPaise(row.amountPaise)),
            const SizedBox(height: 4),
            _StatusChip(status: row.status),
            if (onSendReminder != null)
              IconButton(
                key: Key('billing-reminder-${row.id}'),
                tooltip: 'Send reminder',
                visualDensity: VisualDensity.compact,
                onPressed: onSendReminder,
                icon: const Icon(Icons.notifications_active_outlined, size: 18),
              ),
          ],
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    final color = switch (status) {
      'settled' => Colors.green,
      'in_review' => Colors.orange,
      'rejected' => Colors.red,
      'overdue' => Colors.deepOrange,
      'draft' => Colors.blueGrey,
      _ => Colors.blue,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        _statusLabel(status),
        style: TextStyle(color: color.shade700, fontSize: 11),
      ),
    );
  }
}

class _DepositMetric extends StatelessWidget {
  const _DepositMetric({
    required this.label,
    required this.amountPaise,
    super.key,
  });

  final String label;
  final int amountPaise;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 164,
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label),
            const SizedBox(height: 6),
            Text(formatIndianRupeesFromPaise(amountPaise)),
          ],
        ),
      ),
    ),
  );
}

class _LedgerDetailSheet extends StatelessWidget {
  const _LedgerDetailSheet({required this.row});

  final _LedgerRow row;

  @override
  Widget build(BuildContext context) {
    final charge = row.rentCharge;
    final depositAttempt = row.depositAttempt;
    final content = <Widget>[
      Text(row.lease.tenantName, style: Theme.of(context).textTheme.titleLarge),
      Text('${row.lease.propertyName} · ${row.lease.roomNumber}'),
      const SizedBox(height: 12),
      Text('${row.typeLabel} · ${_statusLabel(row.status)}'),
      Text('Amount: ${formatIndianRupeesFromPaise(row.amountPaise)}'),
      if (charge != null) ...[
        Text('Billing month: ${charge.billingMonth}'),
        Text('Due date: ${charge.dueDate}'),
        const Divider(),
        for (final line in charge.lineItems)
          Text(
            '${line.label}: ${formatIndianRupeesFromPaise(line.amountPaise)}',
          ),
        const Divider(),
        Text('Bill total: ${formatIndianRupeesFromPaise(charge.totalPaise)}'),
        if (row.paymentAttempts.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            'Payment attempt history',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          for (var index = 0; index < row.paymentAttempts.length; index++)
            _PaymentAttemptDetails(
              attempt: row.paymentAttempts[index],
              attemptNumber: index + 1,
            ),
        ],
      ],
      if (depositAttempt != null) ...[
        Text('Installment UTR: ${depositAttempt.transactionRef}'),
        Text('Submitted: ${_dateLabel(depositAttempt.submittedAt)}'),
        if (depositAttempt.rejectionReason != null)
          Text('Rejection reason: ${depositAttempt.rejectionReason}'),
        const SizedBox(height: 8),
        _ProofButton(proofUrl: depositAttempt.proofUrl),
      ],
      const SizedBox(height: 12),
    ];
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.all(20),
        children: content,
      ),
    );
  }
}

class _PaymentAttemptDetails extends StatelessWidget {
  const _PaymentAttemptDetails({
    required this.attempt,
    required this.attemptNumber,
  });

  final BillingLedgerPaymentAttempt attempt;
  final int attemptNumber;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Attempt $attemptNumber · ${_statusLabel(attempt.status == 'pending_verification'
                ? 'in_review'
                : attempt.status == 'verified'
                ? 'settled'
                : 'rejected')}',
          ),
          Text('Submitted: ${_dateLabel(attempt.submittedAt)}'),
          Text('Amount: ${formatIndianRupeesFromPaise(attempt.amountPaise)}'),
          if (attempt.transactionRef != null)
            Text('UTR: ${attempt.transactionRef}'),
          if (attempt.reviewedAt != null)
            Text('Confirmed/reviewed: ${_dateLabel(attempt.reviewedAt!)}'),
          if (attempt.reviewedBy != null)
            Text('Reviewed by landlord UID: ${attempt.reviewedBy}'),
          if (attempt.rejectionReason != null)
            Text('Rejection reason: ${attempt.rejectionReason}'),
          if (attempt.rejectionExplanation != null)
            Text('Note: ${attempt.rejectionExplanation}'),
          if (attempt.proofUrl != null)
            _ProofButton(proofUrl: attempt.proofUrl!),
        ],
      ),
    ),
  );
}

class _ProofButton extends StatelessWidget {
  const _ProofButton({required this.proofUrl});

  final String proofUrl;

  @override
  Widget build(BuildContext context) {
    final uri = Uri.tryParse(proofUrl);
    if (uri == null) return const SizedBox.shrink();
    return TextButton.icon(
      onPressed: () => showDialog<void>(
        context: context,
        builder: (context) => Dialog(
          child: InteractiveViewer(
            child: Image.network(
              uri.toString(),
              errorBuilder: (context, error, stackTrace) => const Padding(
                padding: EdgeInsets.all(24),
                child: Text('Proof image is unavailable.'),
              ),
            ),
          ),
        ),
      ),
      icon: const Icon(Icons.image_outlined),
      label: const Text('View payment proof'),
    );
  }
}

String _rentTypeLabel(BillingLedgerRentCharge charge) {
  final labels = charge.lineItems.map((item) => item.label).toSet();
  return labels.join(' + ');
}

String _statusLabel(String status) => switch (status) {
  'settled' || 'verified' => 'Settled',
  'in_review' || 'pending_verification' => 'In review',
  'rejected' => 'Rejected',
  'overdue' => 'Overdue',
  'draft' => 'Draft',
  'sent' => 'Sent',
  _ => 'Unpaid',
};

String _dateLabel(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

String _monthLabelForKey(String value) {
  final parts = value.split('-');
  final month = int.tryParse(parts.last);
  if (month == null || month < 1 || month > 12) return value;
  return '${_monthNames[month - 1]} ${parts.first}';
}

const _monthNames = [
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
