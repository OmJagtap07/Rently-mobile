import 'dart:convert';

import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart' as pdf;
import 'package:pdf/widgets.dart' as pw;

import '../../design_system/rently_currency.dart';
import '../../design_system/rently_theme.dart';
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
    bool includeHeldDeposits = true,
  }) {
    final rows = _buildRows(snapshot, tenantOverride: tenantId);
    if (tenantId == null || !includeHeldDeposits) return rows;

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

  Future<void> _exportPdf({String? tenantId}) async {
    final range = await _showPdfPeriodDialog();
    if (range == null || !mounted) return;
    final name = tenantId == null ? 'rently-ledger' : 'tenant-statement';
    try {
      final snapshot = await _ledgerRepository.load(
        startDate: range.start,
        endDate: range.end,
      );
      final rows = _exportRows(
        snapshot,
        tenantId: tenantId,
        includeHeldDeposits: false,
      );
      final regularFont = pw.Font.ttf(
        await rootBundle.load('assets/fonts/Inter-Regular.ttf'),
      );
      final boldFont = pw.Font.ttf(
        await rootBundle.load('assets/fonts/Inter-Bold.ttf'),
      );
      final document = pw.Document();
      document.addPage(
        pw.MultiPage(
          theme: pw.ThemeData.withFont(base: regularFont, bold: boldFont),
          pageFormat: pdf.PdfPageFormat.a4.landscape,
          margin: const pw.EdgeInsets.all(24),
          build: (context) => [
            pw.Text(
              tenantId == null ? 'Rently billing ledger' : 'Tenant statement',
              style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 8),
            pw.Text('Report period: ${_dateRangeLabel(range)}'),
            pw.SizedBox(height: 14),
            pw.TableHelper.fromTextArray(
              headers: const [
                'Rent cycle month',
                'Tenant',
                'Property / unit',
                'Type',
                'Amount',
                'Status',
                'Confirmed date',
              ],
              headerStyle: pw.TextStyle(
                fontSize: 8,
                fontWeight: pw.FontWeight.bold,
                color: pdf.PdfColors.white,
              ),
              headerDecoration: const pw.BoxDecoration(
                color: pdf.PdfColor.fromInt(0xFF145C50),
              ),
              cellStyle: const pw.TextStyle(fontSize: 8),
              cellPadding: const pw.EdgeInsets.symmetric(
                horizontal: 6,
                vertical: 7,
              ),
              columnWidths: const {
                0: pw.FlexColumnWidth(1.05),
                1: pw.FlexColumnWidth(1.35),
                2: pw.FlexColumnWidth(1.8),
                3: pw.FlexColumnWidth(1.45),
                4: pw.FlexColumnWidth(1.05),
                5: pw.FlexColumnWidth(0.9),
                6: pw.FlexColumnWidth(1.05),
              },
              cellAlignments: const {
                0: pw.Alignment.centerLeft,
                1: pw.Alignment.centerLeft,
                2: pw.Alignment.centerLeft,
                3: pw.Alignment.centerLeft,
                4: pw.Alignment.centerRight,
                5: pw.Alignment.center,
                6: pw.Alignment.center,
              },
              border: pw.TableBorder(
                horizontalInside: const pw.BorderSide(
                  color: pdf.PdfColor.fromInt(0xFFE0E7E4),
                  width: 0.5,
                ),
                bottom: const pw.BorderSide(
                  color: pdf.PdfColor.fromInt(0xFFE0E7E4),
                  width: 0.5,
                ),
              ),
              data: rows
                  .map((row) {
                    final confirmedAt = _confirmedDateFor(row);
                    final billingMonth = row.rentCharge?.billingMonth;
                    return [
                      billingMonth == null
                          ? '—'
                          : _monthLabelForKey(billingMonth),
                      row.lease.tenantName,
                      '${row.lease.propertyName} / ${row.lease.roomNumber}',
                      row.typeLabel,
                      formatIndianRupeesFromPaise(row.amountPaise),
                      _statusLabel(row.status),
                      confirmedAt?.toIso8601String().substring(0, 10) ?? '',
                    ];
                  })
                  .toList(growable: false),
            ),
          ],
        ),
      );
      final savedPath = await (widget.savePdfAs ?? _saveLedgerPdfAs)(
        name:
            '$name-${_fileDateLabel(range.start)}-'
            '${_fileDateLabel(range.end)}',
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

  Future<DateTimeRange?> _showPdfPeriodDialog() {
    return showDialog<DateTimeRange>(
      context: context,
      builder: (context) => _PdfExportPeriodDialog(
        initialMonth: _selectedMonth,
        initialRange: _customRange,
      ),
    );
  }

  Widget _periodControls() {
    return Row(
      children: [
        Expanded(
          child: Container(
            height: 48,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              border: Border.all(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
              borderRadius: BorderRadius.circular(28),
            ),
            child: Row(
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
            ),
          ),
        ),
        const SizedBox(width: 8),
        OutlinedButton.icon(
          key: const Key('billing-ledger-toggle-filters'),
          onPressed: () => setState(() => _filtersExpanded = !_filtersExpanded),
          icon: const Icon(Icons.tune, size: 18),
          label: Text(
            _activeFilterCount == 0 ? 'Filters' : 'Filters $_activeFilterCount',
          ),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 48),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            shape: const StadiumBorder(),
          ),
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
        if (_activeFilterCount > 0)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              key: const Key('billing-ledger-clear-filters'),
              onPressed: () => setState(() {
                _resetInvalidFilters();
                _typeFilter = _allLedgerFilter;
                _statusFilter = _allLedgerFilter;
              }),
              child: const Text('Clear filters'),
            ),
          ),
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeInOut,
          alignment: Alignment.topCenter,
          child: _filtersExpanded
              ? Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 120),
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
    return Row(
      key: const Key('billing-ledger-summary-cards'),
      children: [
        Expanded(
          child: _LedgerMetric(
            label: 'Expected',
            amountPaise: summary['expected']!,
            icon: Icons.receipt_long_outlined,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _LedgerMetric(
            label: 'Collected',
            amountPaise: summary['collected']!,
            icon: Icons.check_circle_outline,
            emphasized: true,
          ),
        ),
      ],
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
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: _periodControls(),
        ),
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
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '${rows.length} ${rows.length == 1 ? 'record' : 'records'}'
                  '  •  $_periodLabel',
                  key: const Key('billing-ledger-record-count'),
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ),
              OutlinedButton.icon(
                key: const Key('billing-ledger-export-csv'),
                onPressed: () => _exportCsv(snapshot),
                icon: const Icon(Icons.table_view_outlined, size: 17),
                label: const Text('CSV'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  shape: const StadiumBorder(),
                ),
              ),
              const SizedBox(width: 6),
              OutlinedButton.icon(
                key: const Key('billing-ledger-export-pdf'),
                onPressed: () => _exportPdf(),
                icon: const Icon(Icons.picture_as_pdf_outlined, size: 17),
                label: const Text('PDF'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  shape: const StadiumBorder(),
                ),
              ),
              if (_tenantFilter != _allLedgerFilter)
                PopupMenuButton<String>(
                  key: const Key('billing-ledger-tenant-statement-menu'),
                  tooltip: 'Tenant statement',
                  onSelected: (format) {
                    if (format == 'csv') {
                      _exportCsv(snapshot, tenantId: _tenantFilter);
                    } else {
                      _exportPdf(tenantId: _tenantFilter);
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
        Row(
          children: [
            _DepositMetric(
              label: 'Held',
              amountPaise: heldPaise,
              key: const Key('billing-deposits-held'),
              icon: Icons.lock_outline,
            ),
            const _DepositMetric(
              label: 'Refunded',
              amountPaise: 0,
              key: Key('billing-deposits-refunded'),
              icon: Icons.keyboard_return_outlined,
            ),
          ],
        ),
        Card(
          key: const Key('billing-deposits-deducted'),
          margin: const EdgeInsets.only(top: 8),
          child: const ListTile(
            title: Text('Deducted'),
            subtitle: Text('Move-out & damage adjustments'),
            trailing: Text('₹0'),
          ),
        ),
        Container(
          margin: const EdgeInsets.symmetric(vertical: 12),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(RentlyRadii.md),
          ),
          child: const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.info_outline, color: RentlyPalette.evergreen),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Refunds and deductions will appear here when move-out '
                  'settlement is added. No deposit settlement amounts are inferred.',
                ),
              ),
            ],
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
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                leading: Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(RentlyRadii.sm),
                  ),
                  child: const Icon(Icons.savings_outlined),
                ),
                title: Text(lease.tenantName),
                subtitle: Text(
                  '${lease.propertyName} · ${lease.roomNumber}\n'
                  '${deposit.status == 'received' ? 'Received' : deposit.status}',
                ),
                isThreeLine: true,
                trailing: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      formatIndianRupeesFromPaise(deposit.amountVerifiedPaise),
                      style: Theme.of(context).textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 4),
                    _StatusChip(
                      status: deposit.status == 'received'
                          ? 'settled'
                          : 'unpaid',
                    ),
                  ],
                ),
              ),
            ),
        if (attempts.isNotEmpty)
          Row(
            children: [
              Expanded(
                child: Text(
                  'Installment history',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              Text(
                '${attempts.length} ${attempts.length == 1 ? 'entry' : 'entries'}',
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ],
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
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Billing',
                  style: Theme.of(context).textTheme.headlineSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              FilledButton.icon(
                key: const Key('billing-create-bill'),
                onPressed: () => _tabController.animateTo(1),
                icon: const Icon(Icons.add),
                label: const Text('Create bill'),
                style: FilledButton.styleFrom(
                  shape: const StadiumBorder(),
                  backgroundColor: RentlyPalette.evergreenDeep,
                ),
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
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(16),
            ),
            child: TabBar(
              controller: _tabController,
              dividerColor: Colors.transparent,
              indicatorSize: TabBarIndicatorSize.tab,
              indicator: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                borderRadius: BorderRadius.circular(12),
              ),
              labelColor: Theme.of(context).colorScheme.primary,
              unselectedLabelColor: Theme.of(context)
                  .colorScheme
                  .onSurfaceVariant,
              labelStyle: Theme.of(context).textTheme.labelLarge
                  ?.copyWith(fontWeight: FontWeight.w600),
              tabs: const [
                Tab(text: 'Ledger'),
                Tab(text: 'Bills'),
                Tab(text: 'Deposits'),
                Tab(text: 'Reviews'),
              ],
            ),
          ),
        ),
        Expanded(
          child: TabBarView(
            controller: _tabController,
            children: [
              _buildLedgerTab(),
              MonthlyBillingScreen(
                repository: widget.monthlyBillingRepository,
                initialMonth: _selectedMonth,
              ),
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

enum _PdfExportPeriod { month, year, multipleMonths, customDates }

class _PdfExportPeriodDialog extends StatefulWidget {
  const _PdfExportPeriodDialog({
    required this.initialMonth,
    required this.initialRange,
  });

  final DateTime initialMonth;
  final DateTimeRange? initialRange;

  @override
  State<_PdfExportPeriodDialog> createState() => _PdfExportPeriodDialogState();
}

class _PdfExportPeriodDialogState extends State<_PdfExportPeriodDialog> {
  late DateTime _startMonth;
  late DateTime _endMonth;
  late int _year;
  late DateTimeRange? _customRange;
  _PdfExportPeriod _period = _PdfExportPeriod.month;
  String? _error;

  @override
  void initState() {
    super.initState();
    _startMonth = DateTime(widget.initialMonth.year, widget.initialMonth.month);
    _endMonth = _startMonth;
    _year = _startMonth.year;
    _customRange = widget.initialRange;
  }

  DateTime get _firstAllowedDate => DateTime(2000);
  DateTime get _lastAllowedDate => DateTime(DateTime.now().year + 5, 12, 31);

  Future<void> _pickMonth({required bool start}) async {
    final selected = await showDatePicker(
      context: context,
      initialDate: start ? _startMonth : _endMonth,
      firstDate: _firstAllowedDate,
      lastDate: _lastAllowedDate,
      helpText: start
          ? 'Select first report month'
          : 'Select last report month',
    );
    if (selected == null || !mounted) return;
    setState(() {
      final month = DateTime(selected.year, selected.month);
      if (start) {
        _startMonth = month;
      } else {
        _endMonth = month;
      }
      _error = null;
    });
  }

  Future<void> _pickCustomRange() async {
    final firstMonth = _startMonth.isAfter(_endMonth) ? _endMonth : _startMonth;
    final lastMonth = _startMonth.isAfter(_endMonth) ? _startMonth : _endMonth;
    final range = await showDateRangePicker(
      context: context,
      firstDate: _firstAllowedDate,
      lastDate: _lastAllowedDate,
      initialDateRange:
          _customRange ??
          DateTimeRange(
            start: firstMonth,
            end: DateTime(lastMonth.year, lastMonth.month + 1, 0),
          ),
      helpText: 'Select report start and end dates',
    );
    if (range == null || !mounted) return;
    setState(() {
      _customRange = DateTimeRange(
        start: DateTime(range.start.year, range.start.month, range.start.day),
        end: DateTime(range.end.year, range.end.month, range.end.day),
      );
      _error = null;
    });
  }

  DateTimeRange? _resolveRange() {
    switch (_period) {
      case _PdfExportPeriod.month:
        return DateTimeRange(
          start: _startMonth,
          end: DateTime(_startMonth.year, _startMonth.month + 1, 0),
        );
      case _PdfExportPeriod.year:
        return DateTimeRange(
          start: DateTime(_year),
          end: DateTime(_year, 12, 31),
        );
      case _PdfExportPeriod.multipleMonths:
        if (_startMonth.isAfter(_endMonth)) return null;
        return DateTimeRange(
          start: _startMonth,
          end: DateTime(_endMonth.year, _endMonth.month + 1, 0),
        );
      case _PdfExportPeriod.customDates:
        return _customRange;
    }
  }

  void _export() {
    final range = _resolveRange();
    if (range == null) {
      setState(() {
        _error = _period == _PdfExportPeriod.multipleMonths
            ? 'The first month must not be after the last month.'
            : 'Select a valid report date range.';
      });
      return;
    }
    Navigator.of(context).pop(range);
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final years = [for (var year = now.year + 5; year >= 2000; year--) year];
    return AlertDialog(
      title: const Text('Export PDF report'),
      content: SingleChildScrollView(
        child: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<_PdfExportPeriod>(
                key: const Key('pdf-export-period'),
                isExpanded: true,
                initialValue: _period,
                decoration: const InputDecoration(labelText: 'Report period'),
                items: const [
                  DropdownMenuItem(
                    value: _PdfExportPeriod.month,
                    child: Text('Monthly report'),
                  ),
                  DropdownMenuItem(
                    value: _PdfExportPeriod.year,
                    child: Text('Yearly report'),
                  ),
                  DropdownMenuItem(
                    value: _PdfExportPeriod.multipleMonths,
                    child: Text('Multiple months'),
                  ),
                  DropdownMenuItem(
                    value: _PdfExportPeriod.customDates,
                    child: Text('Custom start and end dates'),
                  ),
                ],
                onChanged: (value) {
                  if (value == null) return;
                  setState(() {
                    _period = value;
                    _error = null;
                  });
                },
              ),
              const SizedBox(height: 12),
              if (_period == _PdfExportPeriod.month)
                OutlinedButton.icon(
                  key: const Key('pdf-export-month'),
                  onPressed: () => _pickMonth(start: true),
                  icon: const Icon(Icons.calendar_month),
                  label: Text(_monthLabelForKey(_monthKey(_startMonth))),
                ),
              if (_period == _PdfExportPeriod.year)
                DropdownButtonFormField<int>(
                  key: const Key('pdf-export-year'),
                  isExpanded: true,
                  initialValue: _year,
                  decoration: const InputDecoration(labelText: 'Year'),
                  items: years
                      .map(
                        (year) => DropdownMenuItem(
                          value: year,
                          child: Text(year.toString()),
                        ),
                      )
                      .toList(growable: false),
                  onChanged: (year) {
                    if (year != null) setState(() => _year = year);
                  },
                ),
              if (_period == _PdfExportPeriod.multipleMonths)
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton(
                      key: const Key('pdf-export-start-month'),
                      onPressed: () => _pickMonth(start: true),
                      child: Text(
                        'From ${_monthLabelForKey(_monthKey(_startMonth))}',
                      ),
                    ),
                    OutlinedButton(
                      key: const Key('pdf-export-end-month'),
                      onPressed: () => _pickMonth(start: false),
                      child: Text(
                        'To ${_monthLabelForKey(_monthKey(_endMonth))}',
                      ),
                    ),
                  ],
                ),
              if (_period == _PdfExportPeriod.customDates)
                OutlinedButton.icon(
                  key: const Key('pdf-export-custom-range'),
                  onPressed: _pickCustomRange,
                  icon: const Icon(Icons.date_range),
                  label: Text(
                    _customRange == null
                        ? 'Choose start and end dates'
                        : '${_dateLabel(_customRange!.start)} – '
                              '${_dateLabel(_customRange!.end)}',
                  ),
                ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('pdf-export-confirm'),
          onPressed: _export,
          child: const Text('Export PDF'),
        ),
      ],
    );
  }
}

String _monthKey(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}';

String _fileDateLabel(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

String _dateRangeLabel(DateTimeRange range) =>
    '${_dateLabel(range.start)} – ${_dateLabel(range.end)}';

DateTime? _confirmedDateFor(_LedgerRow row) {
  if (row.depositAttempt?.status == 'verified') {
    return row.depositAttempt?.reviewedAt;
  }
  final verifiedAttempts =
      row.paymentAttempts
          .where((attempt) => attempt.status == 'verified')
          .toList()
        ..sort((left, right) {
          final leftDate = left.reviewedAt ?? DateTime(1);
          final rightDate = right.reviewedAt ?? DateTime(1);
          return leftDate.compareTo(rightDate);
        });
  return verifiedAttempts.isEmpty ? null : verifiedAttempts.last.reviewedAt;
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
    final theme = Theme.of(context);
    final latestAttempt = row.paymentAttempts.isEmpty
        ? null
        : row.paymentAttempts.last;
    final secondary = [
      row.lease.propertyName,
      row.lease.roomNumber,
      row.date == null ? 'Current balance' : _dateLabel(row.date!),
    ].join(' · ');
    return Card(
      key: Key('billing-ledger-row-${row.id}'),
      child: InkWell(
        borderRadius: BorderRadius.circular(RentlyRadii.md),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          row.lease.tenantName,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          secondary,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: RentlyPalette.muted,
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
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 6),
                      _StatusChip(status: row.status),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  if (row.typeLabel.toLowerCase().contains('deposit'))
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainer,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        row.typeLabel,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: RentlyPalette.muted,
                        ),
                      ),
                    )
                  else
                    Expanded(
                      child: Text(
                        row.rentCharge?.billingMonth ?? row.typeLabel,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: RentlyPalette.muted,
                        ),
                      ),
                    ),
                  if (latestAttempt?.transactionRef != null)
                    Expanded(
                      child: Text(
                        'UTR ${latestAttempt!.transactionRef}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.end,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: RentlyPalette.muted,
                        ),
                      ),
                    ),
                  if (onSendReminder != null)
                    IconButton(
                      key: Key('billing-reminder-${row.id}'),
                      tooltip: 'Send reminder',
                      visualDensity: VisualDensity.compact,
                      onPressed: onSendReminder,
                      icon: const Icon(
                        Icons.notifications_active_outlined,
                        size: 18,
                      ),
                    ),
                ],
              ),
            ],
          ),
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

class _LedgerMetric extends StatelessWidget {
  const _LedgerMetric({
    required this.label,
    required this.amountPaise,
    required this.icon,
    this.emphasized = false,
  });

  final String label;
  final int amountPaise;
  final IconData icon;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      color: theme.colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(RentlyRadii.md),
        side: BorderSide(
          color: emphasized
              ? theme.colorScheme.secondary.withValues(alpha: 0.3)
              : theme.colorScheme.outlineVariant,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: RentlyPalette.muted,
                    ),
                  ),
                ),
                Icon(
                  icon,
                  size: 18,
                  color: emphasized
                      ? theme.colorScheme.secondary
                      : RentlyPalette.muted,
                ),
              ],
            ),
            const SizedBox(height: 9),
            FittedBox(
              alignment: Alignment.centerLeft,
              fit: BoxFit.scaleDown,
              child: Text(
                formatIndianRupeesFromPaise(amountPaise),
                style: theme.textTheme.headlineSmall?.copyWith(
                  color: emphasized
                      ? theme.colorScheme.secondary
                      : RentlyPalette.text,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DepositMetric extends StatelessWidget {
  const _DepositMetric({
    required this.label,
    required this.amountPaise,
    required this.icon,
    super.key,
  });

  final String label;
  final int amountPaise;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: Theme.of(context).textTheme.labelLarge
                  ?.copyWith(color: RentlyPalette.muted),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: FittedBox(
                    alignment: Alignment.centerLeft,
                    fit: BoxFit.scaleDown,
                    child: Text(
                      formatIndianRupeesFromPaise(amountPaise),
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(
                            color: RentlyPalette.evergreenDeep,
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                    ),
                  ),
                ),
                Icon(icon, size: 18, color: RentlyPalette.evergreen),
              ],
            ),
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
