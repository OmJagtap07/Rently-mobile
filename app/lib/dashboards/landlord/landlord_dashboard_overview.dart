import 'package:flutter/material.dart';

import '../../design_system/rently_components.dart';
import '../../design_system/rently_currency.dart';
import '../../services/landlord_dashboard_repository.dart';
import '../../services/landlord_financial_report_repository.dart';
import '../../services/landlord_payment_review_repository.dart';
import '../../services/security_deposit_repository.dart';
import '../offerently_dashboard_design.dart';

class LandlordDashboardOverview extends StatefulWidget {
  const LandlordDashboardOverview({
    required this.landlordId,
    required this.onAddProperty,
    required this.onOpenProperty,
    this.onReviewPayments,
    this.onReviewSecurityDeposits,
    this.onViewLedger,
    this.liveRepository,
    this.financialReportRepository,
    this.paymentReviewRepository,
    this.pendingDepositAttemptsStream,
    super.key,
  });

  final String landlordId;
  final VoidCallback onAddProperty;
  final void Function(LandlordDashboardProperty property) onOpenProperty;
  final VoidCallback? onReviewPayments;
  final VoidCallback? onReviewSecurityDeposits;
  final VoidCallback? onViewLedger;
  final LandlordDashboardRepository? liveRepository;
  final LandlordFinancialReportRepository? financialReportRepository;
  final LandlordPaymentReviewRepository? paymentReviewRepository;
  final Stream<List<SecurityDepositAttempt>>? pendingDepositAttemptsStream;

  @override
  State<LandlordDashboardOverview> createState() =>
      _LandlordDashboardOverviewState();
}

class _LandlordDashboardOverviewState extends State<LandlordDashboardOverview> {
  late LandlordDashboardRepository _liveRepository;
  late LandlordFinancialReportRepository _financialReportRepository;
  LandlordPaymentReviewRepository? _paymentReviewRepository;
  late Stream<LandlordDashboardLiveData> _liveDataStream;
  Stream<List<LandlordPaymentReview>>? _pendingReviewsStream;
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
            widget.financialReportRepository ||
        oldWidget.paymentReviewRepository != widget.paymentReviewRepository) {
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
    _paymentReviewRepository = widget.paymentReviewRepository;
    _pendingReviewsStream = null;
    _reportKey = null;
    _reportFuture = null;
  }

  void _listenForDashboardUpdates() {
    _liveDataStream = _liveRepository.watchOverview(widget.landlordId);
  }

  Stream<List<LandlordPaymentReview>> get _watchPendingReviews {
    _pendingReviewsStream ??=
        (_paymentReviewRepository ??= FirebaseLandlordPaymentReviewRepository())
            .watchPendingPayments();
    return _pendingReviewsStream!;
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
    final depositAttemptsStream = widget.pendingDepositAttemptsStream;
    if (depositAttemptsStream == null) {
      return _buildDashboardContent(context, liveData);
    }
    return StreamBuilder<List<SecurityDepositAttempt>>(
      stream: depositAttemptsStream,
      builder: (context, snapshot) => _buildDashboardContent(
        context,
        liveData,
        pendingDepositAttempts: snapshot.data ?? const [],
        depositAttemptsLoading: !snapshot.hasData && !snapshot.hasError,
        depositAttemptsError: snapshot.error,
      ),
    );
  }

  Widget _buildDashboardContent(
    BuildContext context,
    LandlordDashboardLiveData liveData, {
    List<SecurityDepositAttempt> pendingDepositAttempts = const [],
    bool depositAttemptsLoading = false,
    Object? depositAttemptsError,
  }) {
    final reportFuture = _reportsFor(liveData);
    final month = _currentBillingMonth();
    final reportKey =
        '${widget.landlordId}|$month|${liveData.financialRevisionKey}';

    return RefreshIndicator(
      color: OfferentlyDashboardColors.secondary,
      backgroundColor: OfferentlyDashboardColors.surface,
      onRefresh: () => _refresh(liveData),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1280),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 112),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (liveData.properties.isEmpty)
                      _buildEmptyFinancialCard(context)
                    else
                      FutureBuilder<LandlordFinancialReportTotals>(
                        key: ValueKey(reportKey),
                        future: reportFuture,
                        builder: (context, reportSnapshot) {
                          if (reportSnapshot.hasError) {
                            return _buildDashboardError(
                              context,
                              reportSnapshot.error.toString(),
                              () => _retryReports(liveData),
                            );
                          }
                          if (reportSnapshot.connectionState ==
                                  ConnectionState.waiting ||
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
                    const SizedBox(height: 20),
                    _buildOccupancyCard(context, liveData),
                    if (liveData.pendingPaymentCount > 0 ||
                        pendingDepositAttempts.isNotEmpty ||
                        depositAttemptsError != null) ...[
                      const SizedBox(height: 20),
                      _buildActionRequired(
                        context,
                        liveData.pendingPaymentCount,
                        pendingDepositAttempts,
                        depositAttemptsError: depositAttemptsError,
                      ),
                    ],
                    const SizedBox(height: 20),
                    _buildRecentActivity(context, liveData),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyFinancialCard(BuildContext context) {
    return OfferentlyDashboardCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'FINANCIAL PERFORMANCE',
            style: offerentlyDashboardTextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: OfferentlyDashboardColors.outline,
              monospace: true,
              letterSpacing: 0.8,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'No financial reports yet',
            style: offerentlyDashboardTextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: OfferentlyDashboardColors.primary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Add a property to see its rent collection and balance.',
            style: offerentlyDashboardTextStyle(
              color: OfferentlyDashboardColors.muted,
            ),
          ),
          const SizedBox(height: 16),
          _DashboardActionButton(
            label: 'Add property',
            icon: Icons.add,
            onPressed: widget.onAddProperty,
          ),
        ],
      ),
    );
  }

  Widget _buildDashboardError(
    BuildContext context,
    String message,
    VoidCallback onRetry,
  ) {
    return OfferentlyDashboardCard(
      color: OfferentlyDashboardColors.errorBackground,
      borderColor: OfferentlyDashboardColors.errorBorder,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Unable to load financial performance',
            style: offerentlyDashboardTextStyle(
              fontWeight: FontWeight.w700,
              color: OfferentlyDashboardColors.errorText,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            message,
            style: offerentlyDashboardTextStyle(
              fontSize: 12,
              color: OfferentlyDashboardColors.errorText,
            ),
          ),
          const SizedBox(height: 10),
          _DashboardTextButton(label: 'Try again', onPressed: onRetry),
        ],
      ),
    );
  }

  Widget _buildFinancialSkeletons() {
    return OfferentlyDashboardCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _skeletonLine(width: 142, height: 12),
          const SizedBox(height: 10),
          _skeletonLine(width: 200, height: 24),
          const SizedBox(height: 18),
          _skeletonLine(height: 64),
          const SizedBox(height: 14),
          _skeletonLine(height: 10),
          const SizedBox(height: 14),
          for (var index = 0; index < 3; index++) ...[
            _skeletonLine(height: 74),
            if (index < 2) const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }

  Widget _skeletonLine({double? width, required double height}) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: OfferentlyDashboardColors.surfaceContainer,
          borderRadius: BorderRadius.circular(8),
        ),
      ),
    );
  }

  Widget _buildFinancialMetrics(
    BuildContext context,
    LandlordFinancialReportTotals totals,
    String month,
  ) {
    final billed = totals.billed.amountPaise;
    final collected = totals.verifiedCollections.amountPaise;
    final pending = totals.pendingVerification.amountPaise;
    final overdue = totals.overdue.amountPaise;
    final realization = billed == 0 ? null : collected / billed;
    final year = int.parse(month.substring(0, 4));
    final monthNumber = int.parse(month.substring(5, 7));
    final cycleEnd = DateTime(year, monthNumber + 1, 0).day;
    final cycleLabel =
        'Cycle: 01-${cycleEnd.toString().padLeft(2, '0')} '
        '${_shortMonth(monthNumber)}';

    return OfferentlyDashboardCard(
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
                      'FINANCIAL PERFORMANCE',
                      style: offerentlyDashboardTextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        color: OfferentlyDashboardColors.outline,
                        monospace: true,
                        letterSpacing: 0.8,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      _monthLabel(month),
                      style: offerentlyDashboardTextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        color: OfferentlyDashboardColors.primary,
                      ),
                    ),
                  ],
                ),
              ),
              _DashboardPill(
                icon: Icons.lock_clock_outlined,
                label: cycleLabel,
                color: OfferentlyDashboardColors.surfaceLow,
                textColor: OfferentlyDashboardColors.muted,
              ),
            ],
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: OfferentlyDashboardColors.surfaceLow,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0x1ABFC8C5)),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final content = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Total Expected Rent',
                      style: offerentlyDashboardTextStyle(
                        fontSize: 12,
                        color: OfferentlyDashboardColors.muted,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      formatIndianRupeesFromPaise(billed),
                      style: offerentlyDashboardTextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w700,
                        color: OfferentlyDashboardColors.primary,
                        monospace: true,
                      ),
                    ),
                  ],
                );
                final realized = Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.verified_outlined,
                      size: 18,
                      color: OfferentlyDashboardColors.secondary,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      realization == null
                          ? 'No bills issued this month'
                          : '${(realization * 100).toStringAsFixed(1)}% '
                                'target realised',
                      style: offerentlyDashboardTextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: OfferentlyDashboardColors.secondary,
                      ),
                    ),
                  ],
                );
                if (constraints.maxWidth >= 650) {
                  return Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [content, realized],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [content, const SizedBox(height: 8), realized],
                );
              },
            ),
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Realisation Split',
                style: offerentlyDashboardTextStyle(
                  fontSize: 11,
                  color: OfferentlyDashboardColors.muted,
                  monospace: true,
                ),
              ),
              if (realization != null)
                Text(
                  '${(realization * 100).toStringAsFixed(1)}% settled',
                  style: offerentlyDashboardTextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: OfferentlyDashboardColors.primary,
                    monospace: true,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          _RealisationBar(
            expected: billed,
            settled: collected,
            pending: pending,
            overdue: overdue,
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              const spacing = 8.0;
              final columns = constraints.maxWidth < 560 ? 1 : 3;
              final tileWidth =
                  (constraints.maxWidth - (columns - 1) * spacing) / columns;
              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: [
                  SizedBox(
                    width: tileWidth,
                    child: _FinancialMetricTile(
                      label: 'Settled',
                      value: formatIndianRupeesFromPaise(collected),
                      detail: '${totals.verifiedCollections.count} payments',
                      color: OfferentlyDashboardColors.surfaceLow,
                      accent: OfferentlyDashboardColors.secondary,
                    ),
                  ),
                  SizedBox(
                    width: tileWidth,
                    child: _FinancialMetricTile(
                      label: 'Pending Review',
                      value: formatIndianRupeesFromPaise(pending),
                      detail:
                          '${totals.pendingVerification.count} payment'
                          '${totals.pendingVerification.count == 1 ? '' : 's'} '
                          'awaiting review',
                      color: OfferentlyDashboardColors.warningBackground,
                      borderColor: OfferentlyDashboardColors.warningBorder,
                      accent: OfferentlyDashboardColors.warning,
                      textColor: OfferentlyDashboardColors.warningText,
                    ),
                  ),
                  SizedBox(
                    width: tileWidth,
                    child: _FinancialMetricTile(
                      label: 'Overdue',
                      value: formatIndianRupeesFromPaise(overdue),
                      detail:
                          '${totals.overdue.count} overdue '
                          '${totals.overdue.count == 1 ? 'bill' : 'bills'}',
                      color: OfferentlyDashboardColors.errorBackground,
                      borderColor: OfferentlyDashboardColors.errorBorder,
                      accent: OfferentlyDashboardColors.error,
                      textColor: OfferentlyDashboardColors.errorText,
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildOccupancyCard(
    BuildContext context,
    LandlordDashboardLiveData liveData,
  ) {
    final vacantUnits = liveData.totalUnits - liveData.occupiedUnits;
    final occupancy = liveData.totalUnits == 0
        ? null
        : liveData.occupiedUnits / liveData.totalUnits;
    final percentage = occupancy == null
        ? null
        : '${(occupancy * 100).toStringAsFixed(1)}%';
    return OfferentlyDashboardCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const _DashboardSectionIcon(icon: Icons.apartment),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Portfolio Occupancy',
                      style: offerentlyDashboardTextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: OfferentlyDashboardColors.primary,
                      ),
                    ),
                    Text(
                      'Asset utilization across properties',
                      style: offerentlyDashboardTextStyle(
                        fontSize: 12,
                        color: OfferentlyDashboardColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              if (percentage != null)
                _DashboardPill(
                  label: '$percentage occupied',
                  color: OfferentlyDashboardColors.successBackground,
                  textColor: OfferentlyDashboardColors.successText,
                  borderColor: const Color(0xFFA7F3D0),
                  dotColor: OfferentlyDashboardColors.success,
                ),
            ],
          ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, constraints) {
              const spacing = 8.0;
              final columns = constraints.maxWidth < 560 ? 1 : 3;
              final tileWidth =
                  (constraints.maxWidth - (columns - 1) * spacing) / columns;
              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: [
                  SizedBox(
                    width: tileWidth,
                    child: _OccupancyMetricTile(
                      label: 'Occupied Units',
                      count: liveData.occupiedUnits,
                      detail:
                          '${liveData.occupiedUnits} / ${liveData.totalUnits} '
                          'units · Active tenancy contracts',
                      icon: Icons.check_circle_outline,
                      accent: OfferentlyDashboardColors.secondary,
                    ),
                  ),
                  SizedBox(
                    width: tileWidth,
                    child: _OccupancyMetricTile(
                      label: 'Vacant Inventory',
                      count: vacantUnits,
                      detail: '$vacantUnits units available',
                      icon: Icons.meeting_room_outlined,
                      accent: OfferentlyDashboardColors.outline,
                    ),
                  ),
                  SizedBox(
                    width: tileWidth,
                    child: _OccupancyMetricTile(
                      label: 'Managed Properties',
                      count: liveData.properties.length,
                      detail: '${liveData.totalUnits} units in your portfolio',
                      icon: Icons.domain_outlined,
                      accent: OfferentlyDashboardColors.primary,
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildActionRequired(
    BuildContext context,
    int rentCount,
    List<SecurityDepositAttempt> pendingDepositAttempts, {
    Object? depositAttemptsError,
  }) {
    return StreamBuilder<List<LandlordPaymentReview>>(
      stream: _watchPendingReviews,
      builder: (context, snapshot) {
        final reviews = snapshot.data ?? const <LandlordPaymentReview>[];
        final count = rentCount + pendingDepositAttempts.length;
        if (count == 0 && depositAttemptsError == null) {
          return const SizedBox.shrink();
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (count > 0) ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Row(
                  children: [
                    const Icon(
                      Icons.circle,
                      size: 10,
                      color: OfferentlyDashboardColors.warning,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Action Required',
                        style: offerentlyDashboardTextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: OfferentlyDashboardColors.primary,
                        ),
                      ),
                    ),
                    _DashboardPill(
                      label: '$count Pending Review',
                      color: const Color(0xFF86F2E4),
                      textColor: OfferentlyDashboardColors.primary,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],
            if (depositAttemptsError != null)
              _PendingReviewErrorCard(
                message: 'Could not load pending deposit proofs.',
                buttonLabel: 'Review deposits',
                onPressed: widget.onReviewSecurityDeposits,
              )
            else
              for (final attempt in pendingDepositAttempts) ...[
                _PendingDepositReviewCard(
                  attempt: attempt,
                  onReview: widget.onReviewSecurityDeposits,
                ),
                if (attempt != pendingDepositAttempts.last)
                  const SizedBox(height: 8),
              ],
            if (rentCount > 0 && snapshot.hasError)
              _PendingReviewErrorCard(
                message: 'Could not load pending rent payment proofs.',
                buttonLabel: 'Open rent review',
                onPressed: widget.onReviewPayments,
              )
            else if (rentCount > 0 && !snapshot.hasData)
              OfferentlyDashboardCard(
                child: Row(
                  children: [
                    const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: OfferentlyDashboardColors.warning,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      'Loading pending payment proofs',
                      style: offerentlyDashboardTextStyle(
                        color: OfferentlyDashboardColors.muted,
                      ),
                    ),
                  ],
                ),
              )
            else
              for (final review in reviews) ...[
                _PendingReviewCard(
                  review: review,
                  onReview: widget.onReviewPayments,
                ),
                if (review != reviews.last) const SizedBox(height: 8),
              ],
            if (depositAttemptsError == null &&
                rentCount > 0 &&
                snapshot.hasData &&
                reviews.isEmpty &&
                pendingDepositAttempts.isEmpty)
              OfferentlyDashboardCard(
                child: Text(
                  'There are no payment proofs awaiting review.',
                  style: offerentlyDashboardTextStyle(
                    color: OfferentlyDashboardColors.muted,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildRecentActivity(
    BuildContext context,
    LandlordDashboardLiveData liveData,
  ) {
    return OfferentlyDashboardCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const _DashboardSectionIcon(icon: Icons.receipt_long),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Recent Financial Activity',
                      style: offerentlyDashboardTextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: OfferentlyDashboardColors.primary,
                      ),
                    ),
                    Text(
                      'Ledger feeds & payment receipts',
                      style: offerentlyDashboardTextStyle(
                        fontSize: 12,
                        color: OfferentlyDashboardColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              _DashboardTextButton(
                label: 'View Ledger',
                trailingIcon: Icons.chevron_right,
                onPressed: widget.onViewLedger,
              ),
            ],
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Divider(height: 1, color: Color(0x1ABFC8C5)),
          ),
          if (liveData.recentPayments.isEmpty)
            Text(
              'No recent payment activity.',
              style: offerentlyDashboardTextStyle(
                color: OfferentlyDashboardColors.muted,
              ),
            )
          else
            for (
              var index = 0;
              index < liveData.recentPayments.length;
              index++
            ) ...[
              _PaymentActivityCard(payment: liveData.recentPayments[index]),
              if (index < liveData.recentPayments.length - 1)
                const Divider(height: 16, color: Color(0x1ABFC8C5)),
            ],
        ],
      ),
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

class _FinancialMetricTile extends StatelessWidget {
  const _FinancialMetricTile({
    required this.label,
    required this.value,
    required this.detail,
    required this.color,
    required this.accent,
    this.borderColor = const Color(0x1ABFC8C5),
    this.textColor = OfferentlyDashboardColors.primary,
  });

  final String label;
  final String value;
  final String detail;
  final Color color;
  final Color accent;
  final Color borderColor;
  final Color textColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: offerentlyDashboardTextStyle(
                    fontSize: 12,
                    color: textColor == OfferentlyDashboardColors.primary
                        ? OfferentlyDashboardColors.muted
                        : textColor,
                  ),
                ),
              ),
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: accent,
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          FittedBox(
            alignment: Alignment.centerLeft,
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              maxLines: 1,
              style: offerentlyDashboardTextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: textColor,
                monospace: true,
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            detail,
            style: offerentlyDashboardTextStyle(
              fontSize: 10,
              color: accent,
              monospace: true,
            ),
          ),
        ],
      ),
    );
  }
}

class _OccupancyMetricTile extends StatelessWidget {
  const _OccupancyMetricTile({
    required this.label,
    required this.count,
    required this.detail,
    required this.icon,
    required this.accent,
  });

  final String label;
  final int count;
  final String detail;
  final IconData icon;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: OfferentlyDashboardColors.surfaceLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0x1ABFC8C5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: offerentlyDashboardTextStyle(
                    fontSize: 12,
                    color: OfferentlyDashboardColors.muted,
                  ),
                ),
              ),
              Icon(icon, size: 19, color: accent),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            '$count',
            style: offerentlyDashboardTextStyle(
              fontSize: 26,
              fontWeight: FontWeight.w700,
              color: OfferentlyDashboardColors.primary,
              monospace: true,
            ),
          ),
          Text(
            detail,
            style: offerentlyDashboardTextStyle(
              fontSize: 11,
              color: OfferentlyDashboardColors.muted,
              monospace: true,
            ),
          ),
        ],
      ),
    );
  }
}

class _DashboardSectionIcon extends StatelessWidget {
  const _DashboardSectionIcon({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: OfferentlyDashboardColors.surfaceContainer,
        borderRadius: BorderRadius.circular(9),
      ),
      alignment: Alignment.center,
      child: Icon(icon, size: 19, color: OfferentlyDashboardColors.primary),
    );
  }
}

class _DashboardPill extends StatelessWidget {
  const _DashboardPill({
    required this.label,
    required this.color,
    required this.textColor,
    this.icon,
    this.dotColor,
    this.borderColor = Colors.transparent,
  });

  final String label;
  final Color color;
  final Color textColor;
  final IconData? icon;
  final Color? dotColor;
  final Color borderColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(maxWidth: 210, minHeight: 28),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(30),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: OfferentlyDashboardColors.secondary),
            const SizedBox(width: 4),
          ],
          if (dotColor != null) ...[
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: dotColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: offerentlyDashboardTextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: textColor,
                monospace: true,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DashboardActionButton extends StatelessWidget {
  const _DashboardActionButton({
    required this.label,
    required this.icon,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) {
    return Material(
      color: OfferentlyDashboardColors.primaryContainer,
      borderRadius: BorderRadius.circular(40),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(40),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 17, color: OfferentlyDashboardColors.surface),
              const SizedBox(width: 6),
              Text(
                label,
                style: offerentlyDashboardTextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: OfferentlyDashboardColors.surface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DashboardTextButton extends StatelessWidget {
  const _DashboardTextButton({
    required this.label,
    required this.onPressed,
    this.trailingIcon,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? trailingIcon;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: OfferentlyDashboardColors.primary,
        minimumSize: const Size(36, 36),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: offerentlyDashboardTextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: OfferentlyDashboardColors.primary,
          monospace: true,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label),
          if (trailingIcon != null) ...[
            const SizedBox(width: 1),
            Icon(trailingIcon, size: 16),
          ],
        ],
      ),
    );
  }
}

class _PendingReviewErrorCard extends StatelessWidget {
  const _PendingReviewErrorCard({
    required this.message,
    required this.buttonLabel,
    required this.onPressed,
  });

  final String message;
  final String buttonLabel;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return OfferentlyDashboardCard(
      color: OfferentlyDashboardColors.warningBackground,
      borderColor: OfferentlyDashboardColors.warningBorder,
      child: Row(
        children: [
          const Icon(
            Icons.warning_amber_rounded,
            color: OfferentlyDashboardColors.warning,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: offerentlyDashboardTextStyle(
                color: OfferentlyDashboardColors.warningText,
              ),
            ),
          ),
          _DashboardTextButton(label: buttonLabel, onPressed: onPressed),
        ],
      ),
    );
  }
}

class _PendingDepositReviewCard extends StatelessWidget {
  const _PendingDepositReviewCard({
    required this.attempt,
    required this.onReview,
  });

  final SecurityDepositAttempt attempt;
  final VoidCallback? onReview;

  @override
  Widget build(BuildContext context) {
    final location = [
      if (attempt.roomNumber.isNotEmpty) 'Room ${attempt.roomNumber}',
      if (attempt.propertyName.isNotEmpty) attempt.propertyName,
    ].join(', ');
    return OfferentlyDashboardCard(
      padding: const EdgeInsets.all(14),
      accentColor: OfferentlyDashboardColors.warning,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Text(
                attempt.tenantName.isEmpty ? 'Tenant' : attempt.tenantName,
                style: offerentlyDashboardTextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: OfferentlyDashboardColors.primary,
                ),
              ),
              _DashboardPill(
                label: 'Security Deposit',
                color: OfferentlyDashboardColors.warningBackground,
                textColor: OfferentlyDashboardColors.warningText,
                borderColor: OfferentlyDashboardColors.warningBorder,
              ),
            ],
          ),
          if (location.isNotEmpty) ...[
            const SizedBox(height: 5),
            Row(
              children: [
                const Icon(
                  Icons.location_on_outlined,
                  size: 15,
                  color: OfferentlyDashboardColors.outline,
                ),
                const SizedBox(width: 3),
                Expanded(
                  child: Text(
                    location,
                    style: offerentlyDashboardTextStyle(
                      fontSize: 12,
                      color: OfferentlyDashboardColors.muted,
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          _ReviewMetadata(
            icon: Icons.fingerprint,
            label: 'UTR: ${attempt.transactionRef}',
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final amount = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Submitted Amount',
                    style: offerentlyDashboardTextStyle(
                      fontSize: 11,
                      color: OfferentlyDashboardColors.outline,
                    ),
                  ),
                  Text(
                    formatIndianRupeesFromPaise(attempt.amountPaise),
                    style: offerentlyDashboardTextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: OfferentlyDashboardColors.primary,
                      monospace: true,
                    ),
                  ),
                ],
              );
              final button = _DashboardActionButton(
                label: 'Review Deposit',
                icon: Icons.visibility_outlined,
                onPressed: onReview,
              );
              if (constraints.maxWidth >= 500) {
                return Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [amount, button],
                );
              }
              return Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(child: amount),
                  const SizedBox(width: 8),
                  button,
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _PendingReviewCard extends StatelessWidget {
  const _PendingReviewCard({required this.review, required this.onReview});

  final LandlordPaymentReview review;
  final VoidCallback? onReview;

  @override
  Widget build(BuildContext context) {
    final localDate = review.submittedAt.toUtc().add(
      const Duration(hours: 5, minutes: 30),
    );
    return OfferentlyDashboardCard(
      padding: const EdgeInsets.all(14),
      accentColor: OfferentlyDashboardColors.warning,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Text(
                review.tenantName,
                style: offerentlyDashboardTextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: OfferentlyDashboardColors.primary,
                ),
              ),
              _DashboardPill(
                label: '${_monthLabel(review.billingMonth)} Rent',
                color: OfferentlyDashboardColors.warningBackground,
                textColor: OfferentlyDashboardColors.warningText,
                borderColor: OfferentlyDashboardColors.warningBorder,
              ),
            ],
          ),
          const SizedBox(height: 5),
          Row(
            children: [
              const Icon(
                Icons.location_on_outlined,
                size: 15,
                color: OfferentlyDashboardColors.outline,
              ),
              const SizedBox(width: 3),
              Expanded(
                child: Text(
                  'Room ${review.roomNumber}, ${review.propertyName}',
                  style: offerentlyDashboardTextStyle(
                    fontSize: 12,
                    color: OfferentlyDashboardColors.muted,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 14,
            runSpacing: 5,
            children: [
              _ReviewMetadata(
                icon: Icons.account_balance_wallet_outlined,
                label: 'Mode: UPI Payment',
              ),
              _ReviewMetadata(
                icon: Icons.fingerprint,
                label: 'UTR: ${review.transactionRef}',
              ),
              _ReviewMetadata(
                icon: Icons.schedule,
                label: 'Submitted: ${_formatDateTime(localDate)}',
              ),
            ],
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final amount = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Submitted Amount',
                    style: offerentlyDashboardTextStyle(
                      fontSize: 11,
                      color: OfferentlyDashboardColors.outline,
                    ),
                  ),
                  Text(
                    formatIndianRupeesFromPaise(review.amountPaise),
                    style: offerentlyDashboardTextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: OfferentlyDashboardColors.primary,
                      monospace: true,
                    ),
                  ),
                ],
              );
              final button = _DashboardActionButton(
                label: 'Review Proof',
                icon: Icons.visibility_outlined,
                onPressed: onReview,
              );
              if (constraints.maxWidth >= 500) {
                return Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [amount, button],
                );
              }
              return Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(child: amount),
                  const SizedBox(width: 8),
                  button,
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _ReviewMetadata extends StatelessWidget {
  const _ReviewMetadata({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: OfferentlyDashboardColors.secondary),
        const SizedBox(width: 4),
        Text(
          label,
          style: offerentlyDashboardTextStyle(
            fontSize: 10,
            color: OfferentlyDashboardColors.muted,
            monospace: true,
          ),
        ),
      ],
    );
  }
}

class _RealisationBar extends StatelessWidget {
  const _RealisationBar({
    required this.expected,
    required this.settled,
    required this.pending,
    required this.overdue,
  });

  final int expected;
  final int settled;
  final int pending;
  final int overdue;

  @override
  Widget build(BuildContext context) {
    final amounts = [settled, pending, overdue].map((value) {
      return value < 0 ? 0 : value;
    }).toList();
    final total = amounts.fold<int>(0, (sum, value) => sum + value);
    final denominator = expected > total ? expected : total;
    if (denominator == 0) {
      return Container(
        height: 10,
        decoration: BoxDecoration(
          color: OfferentlyDashboardColors.surfaceContainer,
          borderRadius: BorderRadius.circular(8),
        ),
      );
    }
    final remaining = (denominator - total).clamp(0, denominator);
    final segments = [
      (amounts[0], OfferentlyDashboardColors.secondary),
      (amounts[1], OfferentlyDashboardColors.warning),
      (amounts[2], OfferentlyDashboardColors.error),
      (remaining, OfferentlyDashboardColors.surfaceContainer),
    ];
    final flexes = segments
        .map(
          (segment) => segment.$1 == 0
              ? 0
              : (segment.$1 * 1000 / denominator).round().clamp(1, 1000),
        )
        .toList();
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        height: 10,
        child: Row(
          children: [
            for (var index = 0; index < segments.length; index++)
              if (flexes[index] > 0)
                Expanded(
                  flex: flexes[index],
                  child: Container(color: segments[index].$2),
                ),
          ],
        ),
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
      'pending_verification' => 'In review',
      'verified' => 'Settled',
      'rejected' => 'Rejected',
      _ => payment.status,
    };
    final localDate = payment.submittedAt.toUtc().add(
      const Duration(hours: 5, minutes: 30),
    );
    final isVerified = payment.status == 'verified';
    final isRejected = payment.status == 'rejected';
    final iconColor = isRejected
        ? OfferentlyDashboardColors.error
        : isVerified
        ? OfferentlyDashboardColors.success
        : OfferentlyDashboardColors.warning;
    final iconBackground = isRejected
        ? OfferentlyDashboardColors.errorBackground
        : isVerified
        ? OfferentlyDashboardColors.successBackground
        : OfferentlyDashboardColors.warningBackground;
    final valueColor = isRejected
        ? OfferentlyDashboardColors.errorText
        : isVerified
        ? OfferentlyDashboardColors.successText
        : OfferentlyDashboardColors.warningText;
    return Row(
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: iconBackground,
            shape: BoxShape.circle,
            border: Border.all(color: iconColor.withValues(alpha: 0.2)),
          ),
          child: Icon(
            isRejected
                ? Icons.priority_high
                : isVerified
                ? Icons.check
                : Icons.account_balance,
            color: iconColor,
            size: 20,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                payment.propertyName ?? 'Payment activity',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: offerentlyDashboardTextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: OfferentlyDashboardColors.primary,
                ),
              ),
              Text(
                '$statusLabel · ${_formatDateTime(localDate)}',
                style: offerentlyDashboardTextStyle(
                  fontSize: 10,
                  color: OfferentlyDashboardColors.muted,
                  monospace: true,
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
              '${isRejected ? '' : '+'}'
              '${formatIndianRupeesFromPaise(payment.amountPaise)}',
              textAlign: TextAlign.end,
              style: offerentlyDashboardTextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: valueColor,
                monospace: true,
              ),
            ),
            Text(
              statusLabel,
              style: offerentlyDashboardTextStyle(
                fontSize: 10,
                color: valueColor,
                monospace: true,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

String _formatDateTime(DateTime date) {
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
  final hour = date.hour % 12 == 0 ? 12 : date.hour % 12;
  final minute = date.minute.toString().padLeft(2, '0');
  final period = date.hour < 12 ? 'AM' : 'PM';
  return '${monthNames[date.month - 1]} ${date.day}, $hour:$minute $period';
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

String _shortMonth(int monthNumber) {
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
  return monthNames[monthNumber - 1];
}
