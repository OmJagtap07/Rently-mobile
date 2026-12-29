import 'package:flutter/material.dart';

import '../../design_system/rently_brand_mark.dart';
import '../../design_system/rently_theme.dart';
import '../../services/monthly_billing_repository.dart';

class LandlordBillDetailsScreen extends StatelessWidget {
  const LandlordBillDetailsScreen({
    required this.lease,
    required this.charge,
    required this.billingMonth,
    super.key,
  });

  final BillingLease lease;
  final RentChargeRecord charge;
  final String billingMonth;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = _billStatus(charge.status);
    return Scaffold(
      backgroundColor: RentlyPalette.warmNeutral,
      appBar: AppBar(title: const Text('Bill Details')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              children: [
                Container(
                  decoration: BoxDecoration(
                    color: RentlyPalette.warmSurface,
                    borderRadius: BorderRadius.circular(RentlyRadii.lg),
                    border: Border.all(color: RentlyPalette.border),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
                        child: Row(
                          children: [
                            const RentlyBrandMark(size: 42, borderRadius: 12),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Rently',
                                    style: theme.textTheme.titleLarge?.copyWith(
                                      color: RentlyPalette.evergreen,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Text(
                                    'RENT BILL',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: RentlyPalette.muted,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 1.1,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            _BillStatus(
                              label: status.label,
                              color: status.color,
                            ),
                          ],
                        ),
                      ),
                      const Divider(height: 1),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
                        child: Row(
                          children: [
                            Expanded(
                              child: _BillMeta(
                                label: 'BILL NO.',
                                value: charge.id,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: _BillMeta(
                                label: 'RENT CYCLE',
                                value: _monthLabel(billingMonth),
                                alignEnd: true,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
                        child: Container(
                          padding: const EdgeInsets.all(18),
                          decoration: BoxDecoration(
                            color: RentlyPalette.evergreenLight,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'TOTAL DUE',
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: RentlyPalette.evergreen,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                formatPaise(charge.total),
                                style: theme.textTheme.headlineMedium?.copyWith(
                                  color: RentlyPalette.evergreenDeep,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.8,
                                ),
                              ),
                              Text(
                                'Monthly rent: ${formatPaise(lease.currentBaseRent)}',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: RentlyPalette.muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      _BillSection(
                        title: 'PROPERTY AND TENANT',
                        children: [
                          _BillRow('Property', lease.propertyName),
                          _BillRow('Unit', lease.roomNumber),
                          _BillRow('Tenant', lease.tenantName),
                        ],
                      ),
                      _BillSection(
                        title: 'BILL BREAKDOWN',
                        children: [
                          for (final item in charge.lineItems)
                            _BillRow(item.label, formatPaise(item.amount)),
                          _BillRow('Subtotal', formatPaise(charge.subtotal)),
                          _BillRow(
                            'Total',
                            formatPaise(charge.total),
                            emphasized: true,
                          ),
                        ],
                      ),
                      _BillSection(
                        title: 'PAYMENT DETAILS',
                        children: [
                          _BillRow('Due date', _dateLabel(charge.dueDate)),
                          if (charge.updatedAt != null)
                            _BillRow(
                              'Last updated',
                              _dateTimeLabel(charge.updatedAt!.toDate()),
                            ),
                        ],
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
                        child: Text(
                          'This bill was generated in Rently for the selected rent cycle.',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: RentlyPalette.muted,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BillStatus extends StatelessWidget {
  const _BillStatus({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      label.toUpperCase(),
      style: Theme.of(context).textTheme.labelSmall?.copyWith(
        color: color,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.4,
      ),
    ),
  );
}

class _BillMeta extends StatelessWidget {
  const _BillMeta({
    required this.label,
    required this.value,
    this.alignEnd = false,
  });

  final String label;
  final String value;
  final bool alignEnd;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: alignEnd
        ? CrossAxisAlignment.end
        : CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: RentlyPalette.muted,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.6,
        ),
      ),
      const SizedBox(height: 4),
      Text(
        value,
        textAlign: alignEnd ? TextAlign.right : TextAlign.left,
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: RentlyPalette.text, fontWeight: FontWeight.w600),
      ),
    ],
  );
}

class _BillSection extends StatelessWidget {
  const _BillSection({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 6, 20, 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: RentlyPalette.evergreen,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.8,
          ),
        ),
        const SizedBox(height: 8),
        ...children,
        const SizedBox(height: 2),
        const Divider(height: 1),
      ],
    ),
  );
}

class _BillRow extends StatelessWidget {
  const _BillRow(this.label, this.value, {this.emphasized = false});

  final String label;
  final String value;
  final bool emphasized;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            label,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: RentlyPalette.muted),
          ),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: emphasized
                  ? RentlyPalette.evergreenDeep
                  : RentlyPalette.text,
              fontWeight: emphasized ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ],
    ),
  );
}

({String label, Color color}) _billStatus(String status) => switch (status) {
  'paid' => (label: 'Settled', color: const Color(0xFF087F5B)),
  'draft' => (label: 'Draft', color: const Color(0xFF626A67)),
  'overdue' => (label: 'Overdue', color: const Color(0xFFB42318)),
  'payment_pending' => (label: 'In review', color: const Color(0xFF9A6700)),
  'due' => (label: 'Due', color: const Color(0xFF9A6700)),
  _ => (label: 'Sent', color: const Color(0xFF175CD3)),
};

String _monthLabel(String value) {
  final parts = value.split('-');
  if (parts.length != 2) return value;
  final year = int.tryParse(parts[0]);
  final month = int.tryParse(parts[1]);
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
  if (year == null || month == null || month < 1 || month > months.length) {
    return value;
  }
  return '${months[month - 1]} $year';
}

String _dateLabel(String value) {
  final date = DateTime.tryParse(value);
  if (date == null) return value.isEmpty ? '—' : value;
  return '${date.day.toString().padLeft(2, '0')} '
      '${_shortMonth(date.month)} ${date.year}';
}

String _dateTimeLabel(DateTime value) =>
    '${value.day.toString().padLeft(2, '0')} '
    '${_shortMonth(value.month)} ${value.year}';

String _shortMonth(int month) => const [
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
][month - 1];
