import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../../design_system/rently_currency.dart';
import '../../services/monthly_billing_repository.dart';
import '../offerently_dashboard_design.dart';

class LandlordTenantApplication {
  const LandlordTenantApplication({
    required this.id,
    required this.tenantName,
    required this.propertyId,
    required this.propertyName,
    this.tenantPhone,
    this.peopleStaying,
    this.expectedMoveInDate,
    this.occupation,
    this.organizationName,
    this.message,
  });

  final String id;
  final String tenantName;
  final String propertyId;
  final String propertyName;
  final String? tenantPhone;
  final String? peopleStaying;
  final String? expectedMoveInDate;
  final String? occupation;
  final String? organizationName;
  final String? message;

  factory LandlordTenantApplication.fromDocument(
    QueryDocumentSnapshot<Map<String, dynamic>> document,
  ) {
    final data = document.data();
    final details = data['applicationDetails'];
    String? detail(String key) {
      if (details is! Map) return null;
      final value = details[key];
      return value is String && value.trim().isNotEmpty ? value.trim() : null;
    }

    return LandlordTenantApplication(
      id: document.id,
      tenantName: _stringValue(data['tenantName']) ?? 'Applicant',
      propertyId: _stringValue(data['propertyId']) ?? '',
      propertyName: _stringValue(data['propertyName']) ?? 'Property',
      tenantPhone: _stringValue(data['tenantPhone']),
      peopleStaying: detail('peopleStaying'),
      expectedMoveInDate:
          detail('expectedMoveInDate') ??
          _stringValue(data['expectedMoveInDate']) ??
          _stringValue(data['moveInDate']),
      occupation: detail('occupation'),
      organizationName: detail('organizationName'),
      message: _stringValue(data['message']),
    );
  }
}

class LandlordTenantsScreen extends StatelessWidget {
  const LandlordTenantsScreen({
    required this.pendingApplicationsStream,
    required this.activeLeasesStream,
    required this.onReviewApplication,
    required this.onDeclineApplication,
    required this.onManageProperty,
    required this.onUpdateRentDueDay,
    super.key,
  });

  final Stream<QuerySnapshot<Map<String, dynamic>>> pendingApplicationsStream;
  final Stream<QuerySnapshot<Map<String, dynamic>>> activeLeasesStream;
  final ValueChanged<LandlordTenantApplication> onReviewApplication;
  final ValueChanged<LandlordTenantApplication> onDeclineApplication;
  final ValueChanged<BillingLease> onManageProperty;
  final Future<void> Function(BillingLease lease, int rentDueDay)
  onUpdateRentDueDay;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: pendingApplicationsStream,
      builder: (context, applicationsSnapshot) {
        if (applicationsSnapshot.hasError) {
          return _TenantStreamError(error: applicationsSnapshot.error!);
        }
        if (applicationsSnapshot.connectionState == ConnectionState.waiting &&
            !applicationsSnapshot.hasData) {
          return const _TenantLoadingState();
        }

        return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: activeLeasesStream,
          builder: (context, leasesSnapshot) {
            if (leasesSnapshot.hasError) {
              return _TenantStreamError(error: leasesSnapshot.error!);
            }
            if (leasesSnapshot.connectionState == ConnectionState.waiting &&
                !leasesSnapshot.hasData) {
              return const _TenantLoadingState();
            }

            final applications =
                applicationsSnapshot.data?.docs
                    .map(LandlordTenantApplication.fromDocument)
                    .toList(growable: false) ??
                const <LandlordTenantApplication>[];
            final leases =
                leasesSnapshot.data?.docs
                    .map((document) {
                      return BillingLease.fromMap(document.id, document.data());
                    })
                    .toList(growable: false) ??
                const <BillingLease>[];

            return LandlordTenantsContent(
              pendingApplications: applications,
              activeLeases: leases,
              pendingApplicationsFromCache:
                  applicationsSnapshot.data?.metadata.isFromCache ?? false,
              activeLeasesFromCache:
                  leasesSnapshot.data?.metadata.isFromCache ?? false,
              onReviewApplication: onReviewApplication,
              onDeclineApplication: onDeclineApplication,
              onManageProperty: onManageProperty,
              onUpdateRentDueDay: onUpdateRentDueDay,
            );
          },
        );
      },
    );
  }
}

class LandlordTenantsContent extends StatefulWidget {
  const LandlordTenantsContent({
    required this.pendingApplications,
    required this.activeLeases,
    required this.onReviewApplication,
    required this.onDeclineApplication,
    required this.onManageProperty,
    required this.onUpdateRentDueDay,
    this.pendingApplicationsFromCache = false,
    this.activeLeasesFromCache = false,
    super.key,
  });

  final List<LandlordTenantApplication> pendingApplications;
  final List<BillingLease> activeLeases;
  final bool pendingApplicationsFromCache;
  final bool activeLeasesFromCache;
  final ValueChanged<LandlordTenantApplication> onReviewApplication;
  final ValueChanged<LandlordTenantApplication> onDeclineApplication;
  final ValueChanged<BillingLease> onManageProperty;
  final Future<void> Function(BillingLease lease, int rentDueDay)
  onUpdateRentDueDay;

  @override
  State<LandlordTenantsContent> createState() => _LandlordTenantsContentState();
}

enum _TenantListFilter { all, applications, active }

class _LandlordTenantsContentState extends State<LandlordTenantsContent> {
  final TextEditingController _searchController = TextEditingController();
  _TenantListFilter _filter = _TenantListFilter.applications;
  String _searchQuery = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final applications = widget.pendingApplications
        .where((application) => _matchesApplication(application))
        .toList(growable: false);
    final activeLeases = widget.activeLeases
        .where((lease) => _matchesLease(lease))
        .toList(growable: false);
    final visibleApplications = _filter == _TenantListFilter.active
        ? const <LandlordTenantApplication>[]
        : applications;
    final visibleLeases = _filter == _TenantListFilter.applications
        ? const <BillingLease>[]
        : activeLeases;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 112),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Tenants',
                  style: offerentlyDashboardTextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w700,
                    color: OfferentlyDashboardColors.text,
                    letterSpacing: -0.5,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Applications & active residents',
                  style: offerentlyDashboardTextStyle(
                    color: OfferentlyDashboardColors.muted,
                  ),
                ),
                const SizedBox(height: 20),
                _TenantSummaryStrip(
                  pendingCount: widget.pendingApplications.length,
                  activeCount: widget.activeLeases.length,
                ),
                const SizedBox(height: 16),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _TenantFilterPill(
                        label: 'All',
                        selected: _filter == _TenantListFilter.all,
                        onTap: () => _selectFilter(_TenantListFilter.all),
                      ),
                      const SizedBox(width: 8),
                      _TenantFilterPill(
                        label:
                            'Applications (${widget.pendingApplications.length})',
                        selected: _filter == _TenantListFilter.applications,
                        onTap: () =>
                            _selectFilter(_TenantListFilter.applications),
                      ),
                      const SizedBox(width: 8),
                      _TenantFilterPill(
                        label: 'Active (${widget.activeLeases.length})',
                        selected: _filter == _TenantListFilter.active,
                        onTap: () => _selectFilter(_TenantListFilter.active),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _searchController,
                  onChanged: (value) => setState(() {
                    _searchQuery = value.trim().toLowerCase();
                  }),
                  decoration: InputDecoration(
                    hintText: 'Search by tenant name, unit, or property...',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _searchQuery.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear search',
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _searchQuery = '');
                            },
                            icon: const Icon(Icons.close),
                          ),
                    filled: true,
                    fillColor: OfferentlyDashboardColors.surface,
                    hintStyle: offerentlyDashboardTextStyle(
                      color: OfferentlyDashboardColors.outline,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(
                        color: OfferentlyDashboardColors.primary.withValues(
                          alpha: 0.15,
                        ),
                      ),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(
                        color: OfferentlyDashboardColors.primary.withValues(
                          alpha: 0.15,
                        ),
                      ),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(
                        color: OfferentlyDashboardColors.secondary,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                if (visibleApplications.isEmpty && visibleLeases.isEmpty)
                  _emptyState()
                else ...[
                  for (final application in visibleApplications) ...[
                    _PendingApplicationCard(
                      application: application,
                      onReview: () => widget.onReviewApplication(application),
                      onDecline: () => widget.onDeclineApplication(application),
                    ),
                    const SizedBox(height: 12),
                  ],
                  for (final lease in visibleLeases) ...[
                    _ActiveLeaseCard(
                      lease: lease,
                      onManageProperty: () => widget.onManageProperty(lease),
                      onUpdateRentDueDay: (day) =>
                          widget.onUpdateRentDueDay(lease, day),
                    ),
                    const SizedBox(height: 12),
                  ],
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  bool _matchesApplication(LandlordTenantApplication application) {
    final searchable = [
      application.tenantName,
      application.tenantPhone ?? '',
      application.propertyName,
      application.organizationName ?? '',
    ].join(' ');
    return _matchesQuery(searchable);
  }

  bool _matchesLease(BillingLease lease) {
    final searchable = [
      lease.tenantName,
      lease.propertyName,
      lease.roomNumber,
      lease.unitId,
    ].join(' ');
    return _matchesQuery(searchable);
  }

  bool _matchesQuery(String searchable) {
    if (_searchQuery.isEmpty) return true;
    final normalizedSearchable = searchable.toLowerCase();
    return _searchQuery
        .split(RegExp(r'\s+'))
        .where((term) => term.isNotEmpty)
        .every(normalizedSearchable.contains);
  }

  void _selectFilter(_TenantListFilter filter) {
    setState(() => _filter = filter);
  }

  Widget _emptyState() {
    final isSearching = _searchQuery.isNotEmpty;
    final checkingCache =
        (_filter != _TenantListFilter.active &&
            widget.pendingApplications.isEmpty &&
            widget.pendingApplicationsFromCache) ||
        (_filter != _TenantListFilter.applications &&
            widget.activeLeases.isEmpty &&
            widget.activeLeasesFromCache);

    final message = checkingCache
        ? 'Syncing tenant records...'
        : isSearching
        ? 'No tenants match your search.'
        : switch (_filter) {
            _TenantListFilter.applications => 'No pending applications.',
            _TenantListFilter.active => 'No active tenants.',
            _TenantListFilter.all => 'No applications or active tenants yet.',
          };

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 44, horizontal: 24),
      child: Column(
        children: [
          Icon(
            checkingCache
                ? Icons.sync
                : isSearching
                ? Icons.search_off
                : Icons.groups_outlined,
            size: 40,
            color: OfferentlyDashboardColors.outline,
          ),
          const SizedBox(height: 12),
          Text(
            message,
            textAlign: TextAlign.center,
            style: offerentlyDashboardTextStyle(
              color: OfferentlyDashboardColors.muted,
            ),
          ),
          if (!checkingCache &&
              !isSearching &&
              _filter != _TenantListFilter.active) ...[
            const SizedBox(height: 4),
            Text(
              'Share a property join code to receive applications.',
              textAlign: TextAlign.center,
              style: offerentlyDashboardTextStyle(
                fontSize: 12,
                color: OfferentlyDashboardColors.outline,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _TenantSummaryStrip extends StatelessWidget {
  const _TenantSummaryStrip({
    required this.pendingCount,
    required this.activeCount,
  });

  final int pendingCount;
  final int activeCount;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _TenantSummaryCard(
            value: pendingCount,
            label: 'Pending Review',
            color: OfferentlyDashboardColors.primary,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _TenantSummaryCard(
            value: activeCount,
            label: 'Active Leased',
            color: OfferentlyDashboardColors.secondary,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _TenantSummaryCard(
            value: pendingCount + activeCount,
            label: 'Total Portfolio',
            color: OfferentlyDashboardColors.text,
          ),
        ),
      ],
    );
  }
}

class _TenantSummaryCard extends StatelessWidget {
  const _TenantSummaryCard({
    required this.value,
    required this.label,
    required this.color,
  });

  final int value;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 92),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: OfferentlyDashboardColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: OfferentlyDashboardColors.primary.withValues(alpha: 0.1),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            '$value',
            style: offerentlyDashboardTextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w600,
              color: color,
              monospace: true,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: offerentlyDashboardTextStyle(
              fontSize: 10,
              color: OfferentlyDashboardColors.muted,
              monospace: true,
            ),
          ),
        ],
      ),
    );
  }
}

class _TenantFilterPill extends StatelessWidget {
  const _TenantFilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final foreground = selected
        ? OfferentlyDashboardColors.surface
        : OfferentlyDashboardColors.muted;
    return Material(
      color: selected
          ? OfferentlyDashboardColors.primaryContainer
          : OfferentlyDashboardColors.surfaceContainer,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Text(
            label,
            style: offerentlyDashboardTextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: foreground,
              monospace: true,
            ),
          ),
        ),
      ),
    );
  }
}

class _PendingApplicationCard extends StatelessWidget {
  const _PendingApplicationCard({
    required this.application,
    required this.onReview,
    required this.onDecline,
  });

  final LandlordTenantApplication application;
  final VoidCallback onReview;
  final VoidCallback onDecline;

  @override
  Widget build(BuildContext context) {
    final details = <String>[
      if (application.peopleStaying != null)
        '${application.peopleStaying} ${application.peopleStaying == '1' ? 'person' : 'people'}',
      if (application.occupation != null)
        application.occupation == 'student'
            ? 'Student'
            : 'Working professional',
      if (application.expectedMoveInDate != null)
        'Move-in: ${_formatMoveInDate(context, application.expectedMoveInDate!)}',
    ];

    return _TenantCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  application.tenantName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: offerentlyDashboardTextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              const _TenantStatusBadge(
                label: 'Pending Review',
                color: OfferentlyDashboardColors.secondary,
                background: Color(0x4089F5E7),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            application.propertyName,
            style: offerentlyDashboardTextStyle(
              fontSize: 12,
              color: OfferentlyDashboardColors.muted,
            ),
          ),
          if (application.tenantPhone != null) ...[
            const SizedBox(height: 2),
            Text(
              application.tenantPhone!,
              style: offerentlyDashboardTextStyle(
                fontSize: 12,
                color: OfferentlyDashboardColors.muted,
              ),
            ),
          ],
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: OfferentlyDashboardColors.surfaceLow,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Unit & rent',
                    style: offerentlyDashboardTextStyle(
                      fontSize: 12,
                      color: OfferentlyDashboardColors.muted,
                    ),
                  ),
                ),
                Flexible(
                  child: Text(
                    'Confirmed after review',
                    textAlign: TextAlign.end,
                    style: offerentlyDashboardTextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: OfferentlyDashboardColors.primary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (details.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              details.join(' · '),
              style: offerentlyDashboardTextStyle(
                fontSize: 12,
                color: OfferentlyDashboardColors.muted,
              ),
            ),
          ],
          if (application.organizationName != null) ...[
            const SizedBox(height: 4),
            Text(
              '${application.occupation == 'student' ? 'Institution' : 'Company'}: '
              '${application.organizationName}',
              style: offerentlyDashboardTextStyle(
                fontSize: 12,
                color: OfferentlyDashboardColors.muted,
              ),
            ),
          ],
          if (application.message != null) ...[
            const SizedBox(height: 6),
            Text(
              'Note: ${application.message}',
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: offerentlyDashboardTextStyle(
                fontSize: 12,
                color: OfferentlyDashboardColors.muted,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 4,
            children: [
              TextButton(
                onPressed: onDecline,
                style: TextButton.styleFrom(
                  foregroundColor: OfferentlyDashboardColors.error,
                ),
                child: const Text('Decline'),
              ),
              TextButton.icon(
                onPressed: onReview,
                style: TextButton.styleFrom(
                  foregroundColor: OfferentlyDashboardColors.secondary,
                ),
                icon: const Icon(Icons.chevron_right, size: 18),
                iconAlignment: IconAlignment.end,
                label: const Text('Review Application'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ActiveLeaseCard extends StatelessWidget {
  const _ActiveLeaseCard({
    required this.lease,
    required this.onManageProperty,
    required this.onUpdateRentDueDay,
  });

  final BillingLease lease;
  final VoidCallback onManageProperty;
  final Future<void> Function(int rentDueDay) onUpdateRentDueDay;

  Future<void> _editRentDueDay(BuildContext context) async {
    var selectedDay = lease.rentDueDay;
    var isSaving = false;
    String? errorMessage;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Monthly rent due date'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Joined ${formatLeaseJoiningDate(lease.joiningDate)}. '
                'The default due day was based on this date.',
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<int>(
                key: const Key('rent-due-day-selector'),
                initialValue: selectedDay,
                decoration: const InputDecoration(labelText: 'Day of month'),
                items: [
                  for (var day = 1; day <= 31; day++)
                    DropdownMenuItem(
                      value: day,
                      child: Text(formatRentDueDay(day)),
                    ),
                ],
                onChanged: isSaving
                    ? null
                    : (day) {
                        if (day != null) {
                          setDialogState(() => selectedDay = day);
                        }
                      },
              ),
              const SizedBox(height: 8),
              Text(
                'If a month is shorter, rent is due on its final calendar day. '
                'This setting applies to upcoming bills; finalized bills '
                'remain unchanged.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (errorMessage != null) ...[
                const SizedBox(height: 12),
                Text(
                  errorMessage!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: isSaving ? null : () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: isSaving
                  ? null
                  : () async {
                      setDialogState(() {
                        isSaving = true;
                        errorMessage = null;
                      });
                      try {
                        await onUpdateRentDueDay(selectedDay);
                        if (dialogContext.mounted) {
                          Navigator.pop(dialogContext);
                        }
                      } catch (error) {
                        setDialogState(() {
                          isSaving = false;
                          errorMessage =
                              'Could not update the due date: $error';
                        });
                      }
                    },
              child: isSaving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final unitLabel = lease.roomNumber.trim().isEmpty
        ? null
        : 'Unit ${lease.roomNumber.trim()}';

    return _TenantCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  lease.tenantName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: offerentlyDashboardTextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              const _TenantStatusBadge(
                label: 'Active',
                color: OfferentlyDashboardColors.successText,
                background: OfferentlyDashboardColors.successBackground,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            [lease.propertyName, ?unitLabel].join(' · '),
            style: offerentlyDashboardTextStyle(
              fontSize: 12,
              color: OfferentlyDashboardColors.muted,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Joined ${formatLeaseJoiningDate(lease.joiningDate)} · '
            'Monthly due day: ${formatRentDueDay(lease.rentDueDay)}',
            style: offerentlyDashboardTextStyle(
              fontSize: 12,
              color: OfferentlyDashboardColors.muted,
            ),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: OfferentlyDashboardColors.surfaceLow,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Monthly Rent',
                    style: offerentlyDashboardTextStyle(
                      fontSize: 12,
                      color: OfferentlyDashboardColors.muted,
                    ),
                  ),
                ),
                Text(
                  lease.currentBaseRent > 0
                      ? '${formatIndianRupeesFromPaise(lease.currentBaseRent)}/mo'
                      : 'Not set',
                  style: offerentlyDashboardTextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: OfferentlyDashboardColors.primary,
                    monospace: true,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 4,
            children: [
              TextButton.icon(
                key: const Key('edit-tenant-rent-due-day'),
                onPressed: () => _editRentDueDay(context),
                style: TextButton.styleFrom(
                  foregroundColor: OfferentlyDashboardColors.secondary,
                ),
                icon: const Icon(Icons.event_outlined, size: 18),
                label: const Text('Edit due date'),
              ),
              TextButton.icon(
                onPressed: onManageProperty,
                style: TextButton.styleFrom(
                  foregroundColor: OfferentlyDashboardColors.secondary,
                ),
                icon: const Icon(Icons.chevron_right, size: 18),
                iconAlignment: IconAlignment.end,
                label: const Text('Manage Property'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TenantCard extends StatelessWidget {
  const _TenantCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: OfferentlyDashboardColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: OfferentlyDashboardColors.primary.withValues(alpha: 0.1),
        ),
      ),
      child: child,
    );
  }
}

class _TenantStatusBadge extends StatelessWidget {
  const _TenantStatusBadge({
    required this.label,
    required this.color,
    required this.background,
  });

  final String label;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(maxWidth: 148),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: offerentlyDashboardTextStyle(
                fontSize: 10,
                color: color,
                monospace: true,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TenantLoadingState extends StatelessWidget {
  const _TenantLoadingState();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: CircularProgressIndicator(
        color: OfferentlyDashboardColors.primaryContainer,
      ),
    );
  }
}

class _TenantStreamError extends StatelessWidget {
  const _TenantStreamError({required this.error});

  final Object error;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.error_outline,
              color: OfferentlyDashboardColors.error,
              size: 36,
            ),
            const SizedBox(height: 12),
            Text(
              'Could not load tenant records.',
              textAlign: TextAlign.center,
              style: offerentlyDashboardTextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Text(
              '$error',
              textAlign: TextAlign.center,
              style: offerentlyDashboardTextStyle(
                fontSize: 12,
                color: OfferentlyDashboardColors.muted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String? _stringValue(Object? value) {
  return value is String && value.trim().isNotEmpty ? value.trim() : null;
}

String _formatMoveInDate(BuildContext context, String value) {
  final date = DateTime.tryParse(value);
  if (date == null) return value;
  return MaterialLocalizations.of(context).formatMediumDate(date);
}
