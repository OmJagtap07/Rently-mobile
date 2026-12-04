import 'package:flutter/material.dart';

import '../../design_system/rently_components.dart';
import '../../design_system/rently_currency.dart';
import '../../design_system/rently_theme.dart';
import '../../services/landlord_dashboard_repository.dart';
import '../../services/landlord_financial_report_repository.dart';

class LandlordDashboardOverview extends StatefulWidget {
  const LandlordDashboardOverview({
    required this.landlordId,
    required this.onAddProperty,
    required this.onOpenProperty,
    this.liveRepository,
    this.financialReportRepository,
    super.key,
  });

  final String landlordId;
  final VoidCallback onAddProperty;
  final void Function(LandlordDashboardProperty property) onOpenProperty;
  final LandlordDashboardRepository? liveRepository;
  final LandlordFinancialReportRepository? financialReportRepository;

  @override
  State<LandlordDashboardOverview> createState() =>
      _LandlordDashboardOverviewState();
}

class _LandlordDashboardOverviewState extends State<LandlordDashboardOverview> {
  late LandlordDashboardRepository _liveRepository;
  late LandlordFinancialReportRepository _financialReportRepository;
  late Stream<LandlordDashboardLiveData> _liveDataStream;
  String? _reportKey;
  Future<LandlordFinancialReportTotals>? _reportFuture;
  @override
  void initState() {
    super.initState();
    _initializeRepositories();
    _listenForDashboardUpdates();
  }

  @override
  void didUpdateWidget(covariant LandlordDashboardOverview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.landlordId != widget.landlordId ||
        oldWidget.liveRepository != widget.liveRepository ||
        oldWidget.financialReportRepository !=
            widget.financialReportRepository) {
      _initializeRepositories();
      _listenForDashboardUpdates();
    }
  }

  void _initializeRepositories() {
    _liveRepository =
        widget.liveRepository ?? FirebaseLandlordDashboardRepository();
    _financialReportRepository =
        widget.financialReportRepository ??
        FirebaseLandlordFinancialReportRepository.firebase();
    _reportKey = null;
    _reportFuture = null;
  }

  void _listenForDashboardUpdates() {
    _liveDataStream = _liveRepository.watchOverview(widget.landlordId);
  }

  void _retryLiveData() {
    setState(() {
      _listenForDashboardUpdates();
      _reportKey = null;
      _reportFuture = null;
    });
  }

  Future<LandlordFinancialReportTotals> _reportsFor(
    LandlordDashboardLiveData liveData,
  ) {
    final month = _currentBillingMonth();
    final key = '${widget.landlordId}|$month|${liveData.financialRevisionKey}';
    if (_reportKey != key || _reportFuture == null) {
      _reportKey = key;
      _reportFuture = liveData.properties.isEmpty
          ? Future.value(LandlordFinancialReportTotals.zero)
          : _financialReportRepository.loadForProperties(
              landlordId: widget.landlordId,
              month: month,
              propertyIds: liveData.propertyIds,
            );
    }
    return _reportFuture!;
  }

  Future<void> _refresh(LandlordDashboardLiveData liveData) async {
    final month = _currentBillingMonth();
    final key = '${widget.landlordId}|$month|${liveData.financialRevisionKey}';
    final reportFuture = liveData.properties.isEmpty
        ? Future.value(LandlordFinancialReportTotals.zero)
        : _financialReportRepository.loadForProperties(
            landlordId: widget.landlordId,
            month: month,
            propertyIds: liveData.propertyIds,
          );
    setState(() {
      _liveDataStream = _liveRepository.watchOverview(widget.landlordId);
      _reportKey = key;
      _reportFuture = reportFuture;
    });
    await reportFuture.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {},
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<LandlordDashboardLiveData>(
      key: ValueKey(widget.landlordId),
      stream: _liveDataStream,
      builder: (context, snapshot) {
        final liveData = snapshot.data;
        if (snapshot.hasError) {
          return RentlyErrorState(
            message: snapshot.error.toString(),
            onRetry: _retryLiveData,
          );
        }
        if (liveData == null) {
          return const RentlyLoadingState(
            message: 'Loading your property portfolio',
          );
        }
        return _buildDashboard(context, liveData);
      },
    );
  }

  Widget _buildDashboard(
    BuildContext context,
    LandlordDashboardLiveData liveData,
  ) {
    final reportFuture = _reportsFor(liveData);
    final month = _currentBillingMonth();
    final reportKey =
        '${widget.landlordId}|$month|${liveData.financialRevisionKey}';

    return RefreshIndicator(
      onRefresh: () => _refresh(liveData),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(RentlySpacing.lg),
        children: [
          _buildHeading(context, month),
          const SizedBox(height: RentlySpacing.lg),
          _buildOperationalMetrics(context, liveData),
          const SizedBox(height: RentlySpacing.xl),
          RentlySectionHeader(
            title: 'Financial overview',
            trailing: IconButton(
              tooltip: 'Refresh financial overview',
              onPressed: () => _refresh(liveData),
              icon: const Icon(Icons.refresh),
            ),
          ),
          const SizedBox(height: RentlySpacing.md),
          if (liveData.properties.isEmpty)
            const RentlyEmptyState(
              title: 'No financial reports yet',
              message: 'Add a property to see its rent collection and balance.',
              icon: Icons.receipt_long_outlined,
            )
          else
            FutureBuilder<LandlordFinancialReportTotals>(
              key: ValueKey(reportKey),
              future: reportFuture,
              builder: (context, reportSnapshot) {
                if (reportSnapshot.hasError) {
                  return RentlyErrorState(
                    message: reportSnapshot.error.toString(),
                    onRetry: () => _retryReports(liveData),
                  );
                }
                if (reportSnapshot.connectionState == ConnectionState.waiting ||
                    !reportSnapshot.hasData) {
                  return _buildFinancialSkeletons();
                }
                return _buildFinancialMetrics(
                  context,
                  reportSnapshot.data!,
                  month,
                );
              },
            ),
          const SizedBox(height: RentlySpacing.xl),
          RentlySectionHeader(title: 'Recent financial activity'),
          const SizedBox(height: RentlySpacing.md),
          if (liveData.recentPayments.isEmpty)
            const RentlyEmptyState(
              title: 'No recent payment activity',
              message: 'Payment activity will appear here when it is recorded.',
              icon: Icons.payments_outlined,
            )
          else
            ...liveData.recentPayments.map(
              (payment) => Padding(
                padding: const EdgeInsets.only(bottom: RentlySpacing.sm),
                child: _PaymentActivityCard(payment: payment),
              ),
            ),
          const SizedBox(height: RentlySpacing.xl),
          RentlySectionHeader(
            title: 'Properties',
            trailing: IconButton(
              tooltip: 'Add property',
              onPressed: widget.onAddProperty,
              icon: const Icon(Icons.add),
            ),
          ),
          const SizedBox(height: RentlySpacing.md),
          if (liveData.properties.isEmpty)
            RentlyEmptyState(
              title: 'No properties yet',
              message: 'Add a property to start managing your portfolio.',
              icon: Icons.apartment_outlined,
              action: RentlyPrimaryButton(
                label: 'Add property',
                icon: Icons.add,
                onPressed: widget.onAddProperty,
              ),
            )
          else
            ...liveData.properties.map(
              (property) => Padding(
                padding: const EdgeInsets.only(bottom: RentlySpacing.sm),
                child: _PropertyCard(
                  property: property,
                  onTap: () => widget.onOpenProperty(property),
                ),
              ),
            ),
          const SizedBox(height: RentlySpacing.xl),
        ],
      ),
    );
  }

  Widget _buildHeading(BuildContext context, String month) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Portfolio overview',
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const SizedBox(height: RentlySpacing.xs),
              Text(
                _monthLabel(month),
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Refresh dashboard',
          onPressed: _retryLiveData,
          icon: const Icon(Icons.sync),
        ),
      ],
    );
  }

  Widget _buildOperationalMetrics(
    BuildContext context,
    LandlordDashboardLiveData liveData,
  ) {
    final unitDescription = liveData.totalUnits == 0
        ? 'No units recorded'
        : '${liveData.occupiedUnits} of ${liveData.totalUnits} occupied';
    final occupancy = liveData.totalUnits == 0
        ? '—'
        : '${liveData.occupiedUnits * 100 ~/ liveData.totalUnits}%';

    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 720
            ? 4
            : constraints.maxWidth >= 360
            ? 2
            : 1;
        final spacing = RentlySpacing.md;
        final width =
            (constraints.maxWidth - spacing * (columns - 1)) / columns;
        final metrics = [
          _MetricCard(
            label: 'Properties',
            value: '${liveData.properties.length}',
            icon: Icons.apartment_outlined,
          ),
          _MetricCard(
            label: 'Units',
            value: '${liveData.totalUnits}',
            icon: Icons.door_front_door_outlined,
          ),
          _MetricCard(
            label: 'Occupancy',
            value: occupancy,
            detail: unitDescription,
            icon: Icons.pie_chart_outline,
          ),
          _MetricCard(
            label: 'Pending verification',
            value: '${liveData.pendingPaymentCount}',
            detail: 'Payments to review',
            icon: Icons.fact_check_outlined,
          ),
        ];
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final metric in metrics) SizedBox(width: width, child: metric),
          ],
        );
      },
    );
  }

  Widget _buildFinancialSkeletons() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 520 ? 2 : 1;
        final spacing = RentlySpacing.md;
        final width =
            (constraints.maxWidth - spacing * (columns - 1)) / columns;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (var index = 0; index < 2; index++)
              SizedBox(
                width: width,
                child: const RentlyCard(child: RentlyMetricSkeleton()),
              ),
          ],
        );
      },
    );
  }

  Widget _buildFinancialMetrics(
    BuildContext context,
    LandlordFinancialReportTotals totals,
    String month,
  ) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 520 ? 2 : 1;
        final spacing = RentlySpacing.md;
        final width =
            (constraints.maxWidth - spacing * (columns - 1)) / columns;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            SizedBox(
              width: width,
              child: _MetricCard(
                label: 'Collected in ${_monthLabel(month)}',
                value: formatIndianRupeesFromPaise(
                  totals.verifiedCollections.amountPaise,
                ),
                detail: '${totals.verifiedCollections.count} verified payments',
                icon: Icons.trending_up,
                highlighted: true,
              ),
            ),
            SizedBox(
              width: width,
              child: _MetricCard(
                label: 'Outstanding rent',
                value: formatIndianRupeesFromPaise(
                  totals.outstanding.amountPaise,
                ),
                detail: 'For ${_monthLabel(month)} bills',
                icon: Icons.account_balance_wallet_outlined,
              ),
            ),
            SizedBox(
              width: width,
              child: _MetricCard(
                label: 'Security deposits received',
                value: formatIndianRupeesFromPaise(
                  totals.securityDepositsReceived.amountPaise,
                ),
                detail:
                    '${totals.securityDepositsReceived.count} verified deposit installments',
                icon: Icons.lock_outline,
              ),
            ),
            SizedBox(
              width: width,
              child: _MetricCard(
                label: 'Deposit proofs pending',
                value: formatIndianRupeesFromPaise(
                  totals.securityDepositsPending.amountPaise,
                ),
                detail:
                    '${totals.securityDepositsPending.count} awaiting verification',
                icon: Icons.hourglass_top,
              ),
            ),
          ],
        );
      },
    );
  }

  void _retryReports(LandlordDashboardLiveData liveData) {
    setState(() {
      _reportKey = null;
      _reportFuture = null;
      _reportsFor(liveData);
    });
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.label,
    required this.value,
    required this.icon,
    this.detail,
    this.highlighted = false,
  });

  final String label;
  final String value;
  final String? detail;
  final IconData icon;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return RentlyCard(
      color: highlighted ? colors.primaryContainer : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            icon,
            size: 22,
            color: highlighted ? colors.onPrimaryContainer : colors.primary,
          ),
          const SizedBox(height: RentlySpacing.md),
          Text(
            label,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: highlighted
                  ? colors.onPrimaryContainer
                  : colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: RentlySpacing.xs),
          Text(
            value,
            softWrap: true,
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
              color: highlighted ? colors.onPrimaryContainer : colors.onSurface,
            ),
          ),
          if (detail != null) ...[
            const SizedBox(height: RentlySpacing.xs),
            Text(
              detail!,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: highlighted
                    ? colors.onPrimaryContainer
                    : colors.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _PaymentActivityCard extends StatelessWidget {
  const _PaymentActivityCard({required this.payment});

  final LandlordDashboardPaymentActivity payment;

  @override
  Widget build(BuildContext context) {
    final statusLabel = switch (payment.status) {
      'pending_verification' => 'Pending verification',
      'verified' => 'Verified',
      'rejected' => 'Rejected',
      _ => payment.status,
    };
    final localDate = payment.submittedAt.toUtc().add(
      const Duration(hours: 5, minutes: 30),
    );
    return RentlyCard(
      padding: const EdgeInsets.symmetric(
        horizontal: RentlySpacing.lg,
        vertical: RentlySpacing.md,
      ),
      child: Row(
        children: [
          Icon(
            Icons.payments_outlined,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(width: RentlySpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  payment.propertyName ?? 'Payment activity',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: RentlySpacing.xs),
                Text(
                  '$statusLabel · ${_formatDate(localDate)}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(width: RentlySpacing.sm),
          Flexible(
            child: Text(
              formatIndianRupeesFromPaise(payment.amountPaise),
              textAlign: TextAlign.end,
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
        ],
      ),
    );
  }
}

class _PropertyCard extends StatelessWidget {
  const _PropertyCard({required this.property, required this.onTap});

  final LandlordDashboardProperty property;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final name = property.name ?? 'Property name unavailable';
    return RentlyCard(
      onTap: onTap,
      child: Row(
        children: [
          Icon(
            Icons.apartment_outlined,
            size: 28,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(width: RentlySpacing.lg),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: Theme.of(context).textTheme.titleMedium),
                if (property.address != null) ...[
                  const SizedBox(height: RentlySpacing.xs),
                  Text(
                    property.address!,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
                if (property.joinCode != null) ...[
                  const SizedBox(height: RentlySpacing.sm),
                  Text(
                    'Join code: ${property.joinCode}',
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: RentlySpacing.sm),
          const Icon(Icons.chevron_right),
        ],
      ),
    );
  }
}

String _currentBillingMonth() {
  final indiaTime = DateTime.now().toUtc().add(
    const Duration(hours: 5, minutes: 30),
  );
  return '${indiaTime.year.toString().padLeft(4, '0')}-'
      '${indiaTime.month.toString().padLeft(2, '0')}';
}

String _monthLabel(String month) {
  const monthNames = [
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
  final parts = month.split('-');
  final monthNumber = int.parse(parts[1]);
  return '${monthNames[monthNumber - 1]} ${parts[0]}';
}

String _formatDate(DateTime date) {
  const monthNames = [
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
  return '${date.day} ${monthNames[date.month - 1]} ${date.year}';
}
