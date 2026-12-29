import 'package:flutter/material.dart';

import 'landlord_bill_details_screen.dart';
import '../../services/monthly_billing_repository.dart';
import '../../services/property_service.dart';

class MonthlyBillingScreen extends StatefulWidget {
  MonthlyBillingScreen({
    super.key,
    MonthlyBillingRepository? repository,
    DateTime? initialMonth,
  }) : repository = repository ?? PropertyService(),
       initialMonth = initialMonth ?? DateTime.now();

  final MonthlyBillingRepository repository;
  final DateTime initialMonth;

  @override
  State<MonthlyBillingScreen> createState() => _MonthlyBillingScreenState();
}

class _MonthlyBillingScreenState extends State<MonthlyBillingScreen> {
  late DateTime _selectedMonth;
  late final Stream<List<BillingLease>> _activeLeases;
  late Stream<Map<String, RentChargeRecord>> _charges;
  String _billStageFilter = 'all';

  String get _billingMonth =>
      '${_selectedMonth.year.toString().padLeft(4, '0')}-'
      '${_selectedMonth.month.toString().padLeft(2, '0')}';

  String get _monthLabel {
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
    return '${months[_selectedMonth.month - 1]} ${_selectedMonth.year}';
  }

  @override
  void initState() {
    super.initState();
    _selectedMonth = DateTime(
      widget.initialMonth.year,
      widget.initialMonth.month,
    );
    _activeLeases = widget.repository.watchLandlordLeases();
    _watchCharges();
  }

  void _watchCharges() {
    _charges = widget.repository.watchChargesForMonth(_billingMonth);
  }

  void _changeMonth(int offset) {
    setState(() {
      _selectedMonth = DateTime(
        _selectedMonth.year,
        _selectedMonth.month + offset,
      );
      _watchCharges();
    });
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
      _selectedMonth = DateTime(selected.year, selected.month);
      _watchCharges();
    });
  }

  Future<void> _openEditor({
    required BillingLease lease,
    RentChargeRecord? charge,
  }) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => _RentChargeEditor(
        repository: widget.repository,
        lease: lease,
        billingMonth: _billingMonth,
        existingCharge: charge,
      ),
    );
    if (saved == true && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Draft bill saved.')));
    }
  }

  Future<void> _finalize(RentChargeRecord charge) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Send bill?'),
        content: const Text(
          'This sends the bill to the tenant and locks it as a financial '
          'record. Corrections after sending must use an adjustment.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            key: const Key('confirm-finalize-bill'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Send bill'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      final result = await widget.repository.finalize(charge.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Bill sent: ${formatPaise(result.total)}, due ${result.dueDate}.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not finalize bill: $error')),
      );
    }
  }

  void _showBillDetails(BillingLease lease, RentChargeRecord charge) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => LandlordBillDetailsScreen(
          lease: lease,
          charge: charge,
          billingMonth: _billingMonth,
        ),
      ),
    );
  }

  Widget _buildLeaseCard(
    BuildContext context,
    BillingLease lease,
    RentChargeRecord? charge,
  ) {
    final hasDraft = charge?.status == 'draft';
    final finalized = charge != null && !hasDraft;
    final leaseActive = lease.status == 'active';
    final isSettled = charge?.status == 'paid';
    final statusLabel = charge == null
        ? 'Not prepared'
        : hasDraft
        ? 'Draft'
        : isSettled
        ? 'Settled'
        : 'Sent';
    final statusColor = charge == null
        ? Colors.grey
        : hasDraft
        ? Colors.orange
        : isSettled
        ? Colors.green
        : Colors.blue;

    return Card(
      key: Key('billing-lease-${lease.id}'),
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: Theme.of(context)
                      .colorScheme
                      .surfaceContainerLow,
                  foregroundColor: Theme.of(context).colorScheme.primary,
                  child: const Icon(Icons.person_outline),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        lease.tenantName,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      Text(
                        '${lease.propertyName} · Room ${lease.roomNumber}',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: statusColor.shade100,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    statusLabel,
                    style: TextStyle(
                      color: statusColor.shade800,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              'Current rent: ${formatPaise(lease.currentBaseRent)} / month',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            if (charge != null) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  children: [
                    for (final item in charge.lineItems)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            Expanded(child: Text(item.label)),
                            Text(formatPaise(item.amount)),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Expanded(child: Text('Subtotal')),
                  Text(formatPaise(charge.subtotal)),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Total',
                      style: Theme.of(context).textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  Text(
                    formatPaise(charge.total),
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      color: Theme.of(context).colorScheme.primary,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'Due date: ${hasDraft ? rentDueDateForBillingMonth(_billingMonth, lease.rentDueDay) : charge.dueDate}',
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ],
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (leaseActive && (charge == null || hasDraft))
                  OutlinedButton.icon(
                    key: Key('edit-bill-${lease.id}'),
                    onPressed: () => _openEditor(lease: lease, charge: charge),
                    icon: Icon(
                      charge == null ? Icons.add : Icons.edit_outlined,
                    ),
                    label: Text(
                      charge == null ? 'Prepare draft' : 'Edit draft',
                    ),
                    style: OutlinedButton.styleFrom(
                      shape: const StadiumBorder(),
                    ),
                  )
                else if (charge != null)
                  OutlinedButton.icon(
                    key: Key('view-bill-${lease.id}'),
                    onPressed: () => _showBillDetails(lease, charge),
                    icon: const Icon(Icons.receipt_long_outlined),
                    label: const Text('View bill'),
                    style: OutlinedButton.styleFrom(
                      shape: const StadiumBorder(),
                    ),
                  ),
                if (leaseActive && hasDraft && charge != null)
                  ElevatedButton.icon(
                    key: Key('finalize-bill-${lease.id}'),
                    onPressed: () => _finalize(charge),
                    icon: const Icon(Icons.lock_outline),
                    label: const Text('Send bill'),
                    style: ElevatedButton.styleFrom(
                      shape: const StadiumBorder(),
                    ),
                  ),
              ],
            ),
            if (finalized)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(
                  'Sent bills are read-only. Use an adjustment for corrections.',
                  style: TextStyle(fontSize: 12, color: Colors.black54),
                ),
              ),
            if (!leaseActive && hasDraft)
              const Text(
                'This lease has ended. The draft is retained for history and cannot be edited or sent.',
                style: TextStyle(fontSize: 12, color: Colors.black54),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildLeaseContent(
    List<BillingLease> leases,
    AsyncSnapshot<Map<String, RentChargeRecord>> chargeSnapshot,
  ) {
    if (chargeSnapshot.connectionState == ConnectionState.waiting) {
      return const Center(child: CircularProgressIndicator());
    }
    if (chargeSnapshot.hasError) {
      return Center(
        child: Text('Could not load bills: ${chargeSnapshot.error}'),
      );
    }

    final charges = chargeSnapshot.data ?? const {};
    final eligibleLeases = leases
        .where(
          (lease) =>
              lease.status == 'active' ||
              (lease.status == 'ended' && charges.containsKey(lease.id)),
        )
        .where((lease) {
          final charge = charges[lease.id];
          return switch (_billStageFilter) {
            'draft' => charge?.status == 'draft',
            'sent' =>
              charge != null &&
                  charge.status != 'draft' &&
                  charge.status != 'paid',
            'settled' => charge?.status == 'paid',
            _ => true,
          };
        })
        .toList();
    if (eligibleLeases.isEmpty) {
      return const Center(
        child: Text('No active leases are eligible for billing.'),
      );
    }

    return ListView.builder(
      itemCount: eligibleLeases.length,
      padding: const EdgeInsets.only(top: 8, bottom: 24),
      itemBuilder: (context, index) {
        final lease = eligibleLeases[index];
        return _buildLeaseCard(context, lease, charges[lease.id]);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Container(
            height: 52,
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              border: Border.all(color: theme.colorScheme.outlineVariant),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Previous billing month',
                  onPressed: () => _changeMonth(-1),
                  icon: const Icon(Icons.chevron_left),
                ),
                Expanded(
                  child: TextButton.icon(
                    onPressed: _selectMonth,
                    icon: const Icon(Icons.calendar_month),
                    label: Text(
                      _monthLabel,
                      key: const Key('selected-billing-month'),
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Next billing month',
                  onPressed: () => _changeMonth(1),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(28),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SegmentedButton<String>(
                key: const Key('billing-bill-stage-filter'),
                showSelectedIcon: false,
                style: SegmentedButton.styleFrom(
                  selectedBackgroundColor: theme.colorScheme.primary,
                  selectedForegroundColor: theme.colorScheme.onPrimary,
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                ),
                segments: const [
                  ButtonSegment(value: 'all', label: Text('All')),
                  ButtonSegment(value: 'draft', label: Text('Draft')),
                  ButtonSegment(value: 'sent', label: Text('Sent')),
                  ButtonSegment(value: 'settled', label: Text('Settled')),
                ],
                selected: {_billStageFilter},
                onSelectionChanged: (selection) {
                  if (selection.isEmpty) return;
                  setState(() => _billStageFilter = selection.first);
                },
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Each tenant has an individually configured monthly due day.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
        Expanded(
          child: StreamBuilder<List<BillingLease>>(
            stream: _activeLeases,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(
                  child: Text('Could not load leases: ${snapshot.error}'),
                );
              }
              return StreamBuilder<Map<String, RentChargeRecord>>(
                stream: _charges,
                builder: (context, chargeSnapshot) => _buildLeaseContent(
                  snapshot.data ?? const [],
                  chargeSnapshot,
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _OtherChargeFields {
  _OtherChargeFields({String label = '', String amount = ''})
    : labelController = TextEditingController(text: label),
      amountController = TextEditingController(text: amount);

  final TextEditingController labelController;
  final TextEditingController amountController;

  void dispose() {
    labelController.dispose();
    amountController.dispose();
  }
}

class _RentChargeEditor extends StatefulWidget {
  const _RentChargeEditor({
    required this.repository,
    required this.lease,
    required this.billingMonth,
    required this.existingCharge,
  });

  final MonthlyBillingRepository repository;
  final BillingLease lease;
  final String billingMonth;
  final RentChargeRecord? existingCharge;

  @override
  State<_RentChargeEditor> createState() => _RentChargeEditorState();
}

class _RentChargeEditorState extends State<_RentChargeEditor> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _rentController;
  late final TextEditingController _electricityController;
  late final TextEditingController _maintenanceController;
  late final List<_OtherChargeFields> _otherCharges;
  bool _isSaving = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    final items = widget.existingCharge?.lineItems ?? const [];
    String amountFor(String type, {String fallback = '0'}) {
      final matching = items.where((item) => item.type == type).firstOrNull;
      return matching == null ? fallback : _paiseToInput(matching.amount);
    }

    _rentController = TextEditingController(
      text: amountFor(
        'rent',
        fallback: _paiseToInput(widget.lease.currentBaseRent),
      ),
    );
    _electricityController = TextEditingController(
      text: amountFor('electricity'),
    );
    _maintenanceController = TextEditingController(
      text: amountFor('maintenance'),
    );
    _otherCharges = items
        .where((item) => item.type == 'other')
        .map(
          (item) => _OtherChargeFields(
            label: item.label,
            amount: _paiseToInput(item.amount),
          ),
        )
        .toList();
  }

  String _paiseToInput(int amount) {
    final rupees = amount ~/ 100;
    final paise = amount.abs() % 100;
    return paise == 0
        ? '$rupees'
        : '$rupees.${paise.toString().padLeft(2, '0')}';
  }

  List<BillingLineItem>? _lineItems() {
    final rent = parseRupeesToPaise(_rentController.text);
    final electricity = parseRupeesToPaise(_electricityController.text);
    final maintenance = parseRupeesToPaise(_maintenanceController.text);
    if (rent == null || electricity == null || maintenance == null) return null;

    final items = <BillingLineItem>[
      BillingLineItem(type: 'rent', label: 'Rent', amount: rent),
      BillingLineItem(
        type: 'electricity',
        label: 'Electricity',
        amount: electricity,
      ),
      BillingLineItem(
        type: 'maintenance',
        label: 'Maintenance',
        amount: maintenance,
      ),
    ];
    for (final other in _otherCharges) {
      final label = other.labelController.text.trim();
      final amountText = other.amountController.text.trim();
      if (label.isEmpty && amountText.isEmpty) continue;
      final amount = parseRupeesToPaise(amountText);
      if (label.isEmpty || amount == null) return null;
      items.add(BillingLineItem(type: 'other', label: label, amount: amount));
    }
    return items;
  }

  int? get _previewTotal {
    final items = _lineItems();
    if (items == null) return null;
    try {
      return widget.repository.calculateSubtotal(items);
    } on ArgumentError {
      return null;
    }
  }

  String? _validateAmount(String? value) {
    if (parseRupeesToPaise(value ?? '') == null) {
      return 'Enter a valid amount (up to 2 decimal places).';
    }
    return null;
  }

  Future<void> _saveDraft() async {
    if (!_formKey.currentState!.validate()) return;
    final lineItems = _lineItems();
    if (lineItems == null || lineItems.length > 10) {
      setState(() {
        _errorText = lineItems == null
            ? 'Complete each other charge with a label and valid amount.'
            : 'A bill can contain at most 10 line items.';
      });
      return;
    }

    setState(() {
      _isSaving = true;
      _errorText = null;
    });
    try {
      await widget.repository.saveDraft(
        lease: widget.lease,
        billingMonth: widget.billingMonth,
        lineItems: lineItems,
        expectedUpdatedAt: widget.existingCharge?.updatedAt,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _errorText = 'Could not save draft: $error';
      });
    }
  }

  Widget _amountField({
    Key? key,
    required String label,
    required TextEditingController controller,
    bool readOnly = false,
  }) {
    return TextFormField(
      key: key,
      controller: controller,
      readOnly: readOnly,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(
        labelText: label,
        prefixText: '₹ ',
        border: const OutlineInputBorder(),
      ),
      validator: _validateAmount,
      onChanged: (_) => setState(() {}),
    );
  }

  @override
  void dispose() {
    _rentController.dispose();
    _electricityController.dispose();
    _maintenanceController.dispose();
    for (final item in _otherCharges) {
      item.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        20,
        20,
        MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.existingCharge == null
                    ? 'Prepare draft bill'
                    : 'Edit draft bill',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 4),
              Text(
                '${widget.lease.tenantName} · ${widget.lease.propertyName} · '
                'Room ${widget.lease.roomNumber}',
              ),
              Text('Billing month: ${widget.billingMonth}'),
              Text(
                'Due date: ${rentDueDateForBillingMonth(widget.billingMonth, widget.lease.rentDueDay)}',
              ),
              const SizedBox(height: 16),
              _amountField(
                key: const Key('rent-amount'),
                label: 'Monthly rent (from active lease)',
                controller: _rentController,
                readOnly: true,
              ),
              const SizedBox(height: 12),
              _amountField(
                key: const Key('electricity-amount'),
                label: 'Actual electricity charge',
                controller: _electricityController,
              ),
              const SizedBox(height: 12),
              _amountField(
                key: const Key('maintenance-amount'),
                label: 'Maintenance charge',
                controller: _maintenanceController,
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Other charges',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  TextButton.icon(
                    key: const Key('add-other-charge'),
                    onPressed: _otherCharges.length >= 7
                        ? null
                        : () => setState(
                            () => _otherCharges.add(_OtherChargeFields()),
                          ),
                    icon: const Icon(Icons.add),
                    label: Text('Add (${_otherCharges.length}/7)'),
                  ),
                ],
              ),
              for (var index = 0; index < _otherCharges.length; index++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: TextFormField(
                          key: Key('other-label-$index'),
                          controller: _otherCharges[index].labelController,
                          decoration: InputDecoration(
                            labelText: 'Other charge ${index + 1}',
                            border: const OutlineInputBorder(),
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: _amountField(
                          key: Key('other-amount-$index'),
                          label: 'Amount',
                          controller: _otherCharges[index].amountController,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Remove other charge ${index + 1}',
                        onPressed: () {
                          setState(() {
                            _otherCharges.removeAt(index).dispose();
                          });
                        },
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ],
                  ),
                ),
              const Divider(height: 24),
              Row(
                children: [
                  const Expanded(child: Text('Subtotal / total preview')),
                  Text(
                    _previewTotal == null ? '—' : formatPaise(_previewTotal!),
                    key: const Key('draft-total-preview'),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ],
              ),
              const Text(
                'The backend recalculates and validates the total when sent.',
                style: TextStyle(fontSize: 12, color: Colors.black54),
              ),
              if (_errorText != null) ...[
                const SizedBox(height: 8),
                Text(_errorText!, style: const TextStyle(color: Colors.red)),
              ],
              const SizedBox(height: 16),
              ElevatedButton(
                key: const Key('save-draft'),
                onPressed: _isSaving ? null : _saveDraft,
                child: _isSaving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Save draft'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
