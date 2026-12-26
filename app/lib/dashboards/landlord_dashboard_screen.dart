import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../auth/auth_service.dart';
import '../design_system/rently_theme.dart';
import '../models/property_address.dart';
import '../services/property_service.dart';
import '../services/monthly_billing_repository.dart';
import '../services/landlord_payment_review_repository.dart';
import '../services/landlord_payment_history_repository.dart';
import '../services/security_deposit_repository.dart';
import '../services/landlord_payment_profile_repository.dart';
import 'landlord/add_property_screen.dart';
import 'landlord/landlord_dashboard_overview.dart';
import 'landlord/landlord_payment_history_screen.dart';
import 'landlord/landlord_payment_settings_screen.dart';
import 'landlord/landlord_security_deposit_screen.dart';
import 'landlord/landlord_billing_screen.dart';
import 'landlord/property_details_screen.dart';
import 'landlord/landlord_tenants_screen.dart';
import 'offerently_dashboard_design.dart';

class NoAvailableUnitsNotice extends StatelessWidget {
  const NoAvailableUnitsNotice({super.key});

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 8.0),
      child: Text(
        'No units are currently available. This request will remain pending. '
        'You can accept it once a unit becomes vacant.',
        style: TextStyle(color: Colors.red),
      ),
    );
  }
}

class LandlordDashboardScreen extends StatefulWidget {
  const LandlordDashboardScreen({required this.landlordId, super.key});

  final String landlordId;

  @override
  State<LandlordDashboardScreen> createState() =>
      _LandlordDashboardScreenState();
}

class _LandlordDashboardScreenState extends State<LandlordDashboardScreen> {
  int _currentIndex = 0;
  int _billingTabIndex = 0;
  late Stream<QuerySnapshot<Map<String, dynamic>>> _landlordPropertiesStream;
  late Stream<QuerySnapshot<Map<String, dynamic>>> _landlordUnitsStream;
  late Stream<QuerySnapshot<Map<String, dynamic>>> _landlordLeasesStream;
  late Stream<QuerySnapshot<Map<String, dynamic>>> _pendingJoinRequestsStream;
  late Stream<List<SecurityDepositAttempt>> _pendingDepositAttemptsStream;
  String _propertySearchQuery = '';
  String _propertyTypeFilter = 'All';
  final PropertyService _propertyService = PropertyService();
  final LandlordPaymentReviewRepository _paymentReviewRepository =
      FirebaseLandlordPaymentReviewRepository();
  final LandlordPaymentHistoryRepository _paymentHistoryRepository =
      FirebaseLandlordPaymentHistoryRepository();
  final SecurityDepositRepository _securityDepositRepository =
      FirebaseSecurityDepositRepository();
  final LandlordPaymentProfileRepository _landlordPaymentProfileRepository =
      FirebaseLandlordPaymentProfileRepository();

  @override
  void initState() {
    super.initState();
    _landlordPropertiesStream = _propertyService.getLandlordPropertiesStream(
      landlordId: widget.landlordId,
    );
    _landlordUnitsStream = _propertyService.getLandlordUnitsStream();
    _landlordLeasesStream = _propertyService.getLandlordLeasesStream(
      status: 'active',
    );
    _pendingJoinRequestsStream = _propertyService
        .getPendingJoinRequestsStream();
    _pendingDepositAttemptsStream = _securityDepositRepository
        .watchPendingLandlordAttempts();
  }

  Future<void> _showAddPropertyScreen() async {
    final created = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => const AddPropertyScreen()),
    );
    if (!mounted || created != true) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Property created successfully.')),
    );
  }

  // ───────────────────────── ACCEPT REQUEST DIALOG ─────────────────────────

  void _showAcceptDialog({
    required String joinRequestId,
    required String propertyId,
    required String applicantName,
    String? initialJoiningDate,
  }) {
    String? selectedUnitId;
    int selectedDepositPaise = 0;
    final parsedInitialDate = initialJoiningDate != null
        ? DateTime.tryParse(initialJoiningDate)
        : null;
    DateTime joiningDate = parsedInitialDate ?? DateTime.now();
    bool isSubmitting = false;
    final vacantUnitsFuture = FirebaseFirestore.instance
        .collection('units')
        .where('landlordId', isEqualTo: _propertyService.currentUid)
        .where('propertyId', isEqualTo: propertyId)
        .where('status', isEqualTo: 'vacant')
        .get();

    showDialog(
      context: context,
      builder: (dialogCtx) => Theme(
        data: RentlyTheme.light,
        child: StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: RentlyPalette.warmSurface,
              surfaceTintColor: Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
                side: const BorderSide(color: RentlyPalette.border),
              ),
              title: Text('Accept $applicantName'),
              content: FutureBuilder<QuerySnapshot<Map<String, dynamic>>>(
                future: vacantUnitsFuture,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const SizedBox(
                      height: 100,
                      child: Center(child: CircularProgressIndicator()),
                    );
                  }

                  final vacantUnits = snapshot.data?.docs ?? [];
                  QueryDocumentSnapshot<Map<String, dynamic>>? selectedUnit;
                  for (final unit in vacantUnits) {
                    if (unit.id == selectedUnitId) {
                      selectedUnit = unit;
                      break;
                    }
                  }
                  final depositPaise = selectedUnit
                      ?.data()['securityDepositRequiredPaise'];
                  final displayedDepositPaise = depositPaise is int
                      ? depositPaise
                      : 0;
                  if (vacantUnits.isEmpty) {
                    return const NoAvailableUnitsNotice();
                  }

                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Select Room to Assign:',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                        key: const Key('tenant-accept-unit-dropdown'),
                        isExpanded: true,
                        initialValue: selectedUnitId,
                        decoration: const InputDecoration(
                          border: OutlineInputBorder(),
                          filled: true,
                          fillColor: RentlyPalette.warmSurface,
                        ),
                        hint: const Text('Choose vacant room'),
                        items: vacantUnits.map((doc) {
                          final unitData = doc.data();
                          final roomNo = unitData['roomNumber'] ?? 'N/A';
                          final rentPaise = unitData['baseRent'] is int
                              ? unitData['baseRent'] as int
                              : 0;
                          final unitDepositPaise =
                              unitData['securityDepositRequiredPaise'] is int
                              ? unitData['securityDepositRequiredPaise'] as int
                              : 0;
                          return DropdownMenuItem(
                            value: doc.id,
                            child: Text(
                              'Room $roomNo · ${formatPaise(rentPaise)}/mo · '
                              'Deposit ${formatPaise(unitDepositPaise)}',
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.ellipsis,
                            ),
                          );
                        }).toList(),
                        onChanged: (val) {
                          var depositAmount = 0;
                          for (final unit in vacantUnits) {
                            if (unit.id == val) {
                              final configuredDeposit = unit
                                  .data()['securityDepositRequiredPaise'];
                              if (configuredDeposit is int) {
                                depositAmount = configuredDeposit;
                              }
                              break;
                            }
                          }
                          setDialogState(() {
                            selectedUnitId = val;
                            selectedDepositPaise = depositAmount;
                          });
                        },
                      ),
                      if (selectedUnitId != null) ...[
                        const SizedBox(height: 12),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: RentlyPalette.warmNeutral,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: RentlyPalette.border),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.savings_outlined,
                                size: 20,
                                color: RentlyPalette.evergreen,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'Unit security deposit',
                                  style: offerentlyDashboardTextStyle(
                                    fontSize: 13,
                                    color: RentlyPalette.muted,
                                  ),
                                ),
                              ),
                              Text(
                                formatPaise(displayedDepositPaise),
                                style: offerentlyDashboardTextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: RentlyPalette.evergreen,
                                  monospace: true,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'This unit’s saved deposit will be assigned to the tenant.',
                          style: offerentlyDashboardTextStyle(
                            fontSize: 11,
                            color: RentlyPalette.muted,
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      const Text(
                        'Joining Date:',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Text(
                            '${joiningDate.year}-${joiningDate.month.toString().padLeft(2, '0')}-${joiningDate.day.toString().padLeft(2, '0')}',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const Spacer(),
                          TextButton(
                            onPressed: () async {
                              final firstDateYear = joiningDate.year < 2020
                                  ? joiningDate.year
                                  : 2020;
                              final lastDateYear = joiningDate.year > 2035
                                  ? joiningDate.year + 10
                                  : 2045;
                              final picked = await showDatePicker(
                                context: context,
                                initialDate: joiningDate,
                                firstDate: DateTime(firstDateYear),
                                lastDate: DateTime(lastDateYear),
                              );
                              if (picked != null) {
                                setDialogState(() => joiningDate = picked);
                              }
                            },
                            child: const Text('Change'),
                          ),
                        ],
                      ),
                    ],
                  );
                },
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogCtx),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  onPressed: (selectedUnitId == null || isSubmitting)
                      ? null
                      : () async {
                          setDialogState(() => isSubmitting = true);
                          final dateStr =
                              '${joiningDate.year}-${joiningDate.month.toString().padLeft(2, '0')}-${joiningDate.day.toString().padLeft(2, '0')}';
                          try {
                            await _propertyService.acceptJoinRequest(
                              joinRequestId: joinRequestId,
                              unitId: selectedUnitId!,
                              securityDepositRequiredPaise:
                                  selectedDepositPaise,
                              joiningDate: dateStr,
                            );
                            if (!mounted || !dialogCtx.mounted) return;
                            Navigator.pop(dialogCtx);
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Tenant accepted and lease created!',
                                ),
                              ),
                            );
                          } catch (e) {
                            if (!mounted || !dialogCtx.mounted) return;
                            setDialogState(() => isSubmitting = false);
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Failed to accept: $e')),
                            );
                          }
                        },
                  child: isSubmitting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Confirm & Create Lease'),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  // ───────────────────────── TAB 1: DASHBOARD ─────────────────────────

  Widget _buildDashboardTab() {
    return LandlordDashboardOverview(
      landlordId: widget.landlordId,
      onAddProperty: _showAddPropertyScreen,
      paymentReviewRepository: _paymentReviewRepository,
      pendingDepositAttemptsStream: _pendingDepositAttemptsStream,
      onReviewPayments: () => setState(() {
        _currentIndex = 3;
        _billingTabIndex = 3;
      }),
      onReviewSecurityDeposits: () => setState(() {
        _currentIndex = 3;
        _billingTabIndex = 3;
      }),
      onViewLedger: () => setState(() {
        _currentIndex = 3;
        _billingTabIndex = 0;
      }),
      onOpenProperty: (property) {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => PropertyDetailsScreen(
              propertyId: property.id,
              propertyData: property.data,
              onAssignTenant: _openTenantRequestsFromProperty,
            ),
          ),
        );
      },
    );
  }

  // ───────────────────────── TAB 2: JOIN REQUESTS ─────────────────────────

  Widget _buildJoinRequestsTab(
    AsyncSnapshot<QuerySnapshot<Map<String, dynamic>>> propertiesSnapshot,
  ) {
    return LandlordTenantsScreen(
      pendingApplicationsStream: _pendingJoinRequestsStream,
      activeLeasesStream: _landlordLeasesStream,
      onReviewApplication: (application) {
        _showAcceptDialog(
          joinRequestId: application.id,
          propertyId: application.propertyId,
          applicantName: application.tenantName,
          initialJoiningDate: application.expectedMoveInDate,
        );
      },
      onDeclineApplication: _confirmDeclineApplication,
      onUpdateRentDueDay: (lease, rentDueDay) => _propertyService
          .updateLeaseRentDueDay(leaseId: lease.id, rentDueDay: rentDueDay),
      onManageProperty: (lease) {
        final propertyDocs = propertiesSnapshot.data?.docs ?? const [];
        QueryDocumentSnapshot<Map<String, dynamic>>? property;
        for (final document in propertyDocs) {
          if (document.id == lease.propertyId) {
            property = document;
            break;
          }
        }
        if (property == null) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('This property is no longer available.'),
            ),
          );
          return;
        }
        final propertyId = property.id;
        final propertyData = property.data();
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => PropertyDetailsScreen(
              propertyId: propertyId,
              propertyData: propertyData,
              onAssignTenant: _openTenantRequestsFromProperty,
            ),
          ),
        );
      },
    );
  }

  Future<void> _confirmDeclineApplication(
    LandlordTenantApplication application,
  ) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Decline application?'),
        content: Text(
          'Are you sure you want to decline ${application.tenantName}?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Decline'),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    try {
      await _propertyService.rejectJoinRequest(application.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Application declined.')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not decline application: $error')),
      );
    }
  }

  Widget _buildPropertiesTab(
    AsyncSnapshot<QuerySnapshot<Map<String, dynamic>>> propertiesSnapshot,
  ) {
    final properties = propertiesSnapshot.data?.docs ?? const [];
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _landlordUnitsStream,
      builder: (context, unitsSnapshot) {
        return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: _landlordLeasesStream,
          builder: (context, leasesSnapshot) {
            return _buildPropertyPortfolio(
              properties: properties,
              units: unitsSnapshot.data?.docs ?? const [],
              leases: leasesSnapshot.data?.docs ?? const [],
              propertiesLoading:
                  propertiesSnapshot.connectionState ==
                          ConnectionState.waiting &&
                      !propertiesSnapshot.hasData &&
                      !propertiesSnapshot.hasError ||
                  (propertiesSnapshot.hasData &&
                      propertiesSnapshot.data!.metadata.isFromCache &&
                      properties.isEmpty &&
                      !propertiesSnapshot.hasError),
              propertiesFromCache:
                  propertiesSnapshot.hasData &&
                  propertiesSnapshot.data!.metadata.isFromCache,
              unitsLoading:
                  unitsSnapshot.connectionState == ConnectionState.waiting &&
                  !unitsSnapshot.hasData &&
                  !unitsSnapshot.hasError,
              leasesLoading:
                  leasesSnapshot.connectionState == ConnectionState.waiting &&
                  !leasesSnapshot.hasData &&
                  !leasesSnapshot.hasError,
              propertiesError: propertiesSnapshot.error,
              unitsError: unitsSnapshot.error,
              leasesError: leasesSnapshot.error,
            );
          },
        );
      },
    );
  }

  Widget _buildPropertyPortfolio({
    required List<QueryDocumentSnapshot<Map<String, dynamic>>> properties,
    required List<QueryDocumentSnapshot<Map<String, dynamic>>> units,
    required List<QueryDocumentSnapshot<Map<String, dynamic>>> leases,
    required bool propertiesLoading,
    required bool propertiesFromCache,
    required bool unitsLoading,
    required bool leasesLoading,
    required Object? propertiesError,
    required Object? unitsError,
    required Object? leasesError,
  }) {
    final occupiedUnits = units
        .where((unit) => unit.data()['status'] == 'occupied')
        .length;
    final activeRentByProperty = <String, int>{};
    for (final lease in leases) {
      final data = lease.data();
      final propertyId = data['propertyId'];
      final rent = data['currentBaseRent'];
      if (propertyId is String && rent is int && rent > 0) {
        activeRentByProperty.update(
          propertyId,
          (total) => total + rent,
          ifAbsent: () => rent,
        );
      }
    }

    final query = _propertySearchQuery.trim().toLowerCase();
    final visibleProperties = properties
        .where((document) {
          final data = document.data();
          final propertyType = data['propertyType'] is String
              ? (data['propertyType'] as String).trim()
              : '';
          if (_propertyTypeFilter != 'All' &&
              propertyType.toLowerCase() != _propertyTypeFilter.toLowerCase()) {
            return false;
          }
          if (query.isEmpty) return true;
          final searchText = [
            data['name'] is String ? data['name'] as String : '',
            displayPropertyAddress(data),
            data['city'] is String ? data['city'] as String : '',
          ].join(' ').toLowerCase();
          return searchText.contains(query);
        })
        .toList(growable: false);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 112),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Properties',
                            style: offerentlyDashboardTextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w700,
                              color: OfferentlyDashboardColors.primary,
                            ),
                          ),
                          Text(
                            'Portfolio & unit occupancy overview',
                            style: offerentlyDashboardTextStyle(
                              fontSize: 13,
                              color: OfferentlyDashboardColors.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      onPressed: _showAddPropertyScreen,
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('Add Property'),
                      style: FilledButton.styleFrom(
                        backgroundColor:
                            OfferentlyDashboardColors.primaryContainer,
                        foregroundColor: OfferentlyDashboardColors.surface,
                        shape: const StadiumBorder(),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: _LandlordPortfolioMetric(
                        label: 'PROPERTIES',
                        value: propertiesLoading
                            ? '…'
                            : propertiesError != null
                            ? '—'
                            : '${properties.length}',
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _LandlordPortfolioMetric(
                        label: 'TOTAL UNITS',
                        value: unitsLoading
                            ? '…'
                            : unitsError != null
                            ? '—'
                            : '${units.length}',
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _LandlordPortfolioMetric(
                        label: 'OCCUPANCY',
                        value: unitsLoading
                            ? '…'
                            : unitsError != null
                            ? '—'
                            : units.isEmpty
                            ? '0%'
                            : '${(occupiedUnits * 100 / units.length).round()}%',
                        valueColor: OfferentlyDashboardColors.secondary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                TextField(
                  key: const Key('property-search-field'),
                  onChanged: (value) =>
                      setState(() => _propertySearchQuery = value),
                  decoration: InputDecoration(
                    hintText: 'Search properties by name or city...',
                    prefixIcon: const Icon(Icons.search),
                    filled: true,
                    fillColor: OfferentlyDashboardColors.surface,
                    contentPadding: const EdgeInsets.symmetric(vertical: 14),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(
                        color: OfferentlyDashboardColors.outlineVariant
                            .withValues(alpha: 0.55),
                      ),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(
                        color: OfferentlyDashboardColors.outlineVariant
                            .withValues(alpha: 0.55),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final type in const [
                        'All',
                        'Apartment',
                        'House',
                        'PG',
                      ]) ...[
                        ChoiceChip(
                          label: Text(type),
                          selected: _propertyTypeFilter == type,
                          onSelected: (_) =>
                              setState(() => _propertyTypeFilter = type),
                          selectedColor:
                              OfferentlyDashboardColors.primaryContainer,
                          labelStyle: TextStyle(
                            color: _propertyTypeFilter == type
                                ? OfferentlyDashboardColors.surface
                                : OfferentlyDashboardColors.muted,
                            fontWeight: FontWeight.w600,
                          ),
                          side: BorderSide(
                            color: OfferentlyDashboardColors.outlineVariant
                                .withValues(alpha: 0.6),
                          ),
                          showCheckmark: false,
                        ),
                        const SizedBox(width: 8),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                if (propertiesError != null)
                  _PropertyDataNotice(
                    message: 'Unable to load properties: $propertiesError',
                  ),
                if (unitsError != null)
                  _PropertyDataNotice(
                    message: 'Unit occupancy is unavailable: $unitsError',
                  ),
                if (leasesError != null)
                  _PropertyDataNotice(
                    message:
                        'Monthly rent totals are unavailable: $leasesError',
                  ),
                if (propertiesLoading)
                  OfferentlyDashboardCard(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        SizedBox(width: 10),
                        Text(
                          propertiesFromCache
                              ? 'Checking for properties...'
                              : 'Loading properties...',
                        ),
                      ],
                    ),
                  )
                else if (properties.isEmpty && propertiesError == null)
                  OfferentlyDashboardCard(
                    child: Column(
                      children: [
                        const Icon(
                          Icons.apartment_outlined,
                          size: 36,
                          color: OfferentlyDashboardColors.secondary,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'No properties have been added yet.',
                          textAlign: TextAlign.center,
                          style: offerentlyDashboardTextStyle(
                            color: OfferentlyDashboardColors.muted,
                          ),
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          onPressed: _showAddPropertyScreen,
                          icon: const Icon(Icons.add),
                          label: const Text('Add your first property'),
                        ),
                      ],
                    ),
                  )
                else if (properties.isNotEmpty && visibleProperties.isEmpty)
                  OfferentlyDashboardCard(
                    child: Column(
                      children: [
                        const Icon(
                          Icons.search_off,
                          size: 36,
                          color: OfferentlyDashboardColors.secondary,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'No properties match your search.',
                          textAlign: TextAlign.center,
                          style: offerentlyDashboardTextStyle(
                            color: OfferentlyDashboardColors.muted,
                          ),
                        ),
                      ],
                    ),
                  )
                else if (!propertiesLoading && properties.isNotEmpty)
                  for (final document in visibleProperties) ...[
                    Builder(
                      builder: (context) {
                        final data = document.data();
                        final propertyUnits = units
                            .where(
                              (unit) =>
                                  unit.data()['propertyId'] == document.id,
                            )
                            .toList(growable: false);
                        final photoUrls = data['photoUrls'];
                        final photoUrl =
                            photoUrls is List &&
                                photoUrls.isNotEmpty &&
                                photoUrls.first is String
                            ? (photoUrls.first as String).trim()
                            : null;
                        final amenities = data['amenities'] is List
                            ? (data['amenities'] as List)
                                  .whereType<String>()
                                  .toList(growable: false)
                            : const <String>[];
                        final locality = data['locality'] is String
                            ? (data['locality'] as String).trim()
                            : '';
                        final city = data['city'] is String
                            ? (data['city'] as String).trim()
                            : '';
                        final location = [
                          locality,
                          city,
                        ].where((value) => value.isNotEmpty).join(', ');
                        final propertyId = document.id;
                        void openDetails() => Navigator.push(
                          context,
                          MaterialPageRoute<void>(
                            builder: (_) => PropertyDetailsScreen(
                              propertyId: propertyId,
                              propertyData: data,
                              onAssignTenant: _openTenantRequestsFromProperty,
                            ),
                          ),
                        );

                        return Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: _LandlordPropertyTile(
                            name: data['name'] is String
                                ? (data['name'] as String).trim()
                                : 'Property name unavailable',
                            address: location.isEmpty
                                ? displayPropertyAddress(data)
                                : location,
                            propertyType: data['propertyType'] is String
                                ? (data['propertyType'] as String).trim()
                                : 'Property',
                            photoUrl: photoUrl,
                            amenities: amenities,
                            unitCount: unitsLoading || unitsError != null
                                ? null
                                : propertyUnits.length,
                            occupiedUnits: unitsLoading || unitsError != null
                                ? null
                                : propertyUnits
                                      .where(
                                        (unit) =>
                                            unit.data()['status'] == 'occupied',
                                      )
                                      .length,
                            monthlyRentPaise:
                                leasesLoading || leasesError != null
                                ? null
                                : activeRentByProperty[propertyId] ?? 0,
                            onTap: openDetails,
                            onManage: openDetails,
                          ),
                        );
                      },
                    ),
                  ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  void _openTenantRequestsFromProperty() {
    if (Navigator.of(context).canPop()) Navigator.of(context).pop();
    setState(() => _currentIndex = 2);
  }

  Future<void> _openLandlordPaymentSettings() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => LandlordPaymentSettingsScreen(
          landlordId: widget.landlordId,
          repository: _landlordPaymentProfileRepository,
        ),
      ),
    );
  }

  Widget _buildProfileTab() {
    final user = FirebaseAuth.instance.currentUser;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Profile',
                  style: offerentlyDashboardTextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: OfferentlyDashboardColors.primary,
                  ),
                ),
                const SizedBox(height: 14),
                OfferentlyDashboardCard(
                  child: Row(
                    children: [
                      const CircleAvatar(
                        radius: 24,
                        backgroundColor:
                            OfferentlyDashboardColors.surfaceContainer,
                        child: Icon(
                          Icons.person_outline,
                          color: OfferentlyDashboardColors.primary,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              user?.displayName ?? 'Landlord',
                              style: offerentlyDashboardTextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: OfferentlyDashboardColors.primary,
                              ),
                            ),
                            if (user?.email case final email?)
                              Text(
                                email,
                                style: offerentlyDashboardTextStyle(
                                  fontSize: 12,
                                  color: OfferentlyDashboardColors.muted,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                _LandlordProfileAction(
                  icon: Icons.account_balance_wallet_outlined,
                  label: 'UPI payment settings',
                  onTap: _openLandlordPaymentSettings,
                ),
                _LandlordProfileAction(
                  icon: Icons.lock_outline,
                  label: 'Security deposits',
                  onTap: () => setState(() => _currentIndex = 6),
                ),
                _LandlordProfileAction(
                  icon: Icons.receipt_long_outlined,
                  label: 'Payment history',
                  onTap: () => setState(() => _currentIndex = 7),
                ),
                _LandlordProfileAction(
                  icon: Icons.logout,
                  label: 'Sign out',
                  isDestructive: true,
                  onTap: () => AuthService().signOut(),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _landlordPropertiesStream,
      builder: (context, propertiesSnapshot) {
        final portfolioLabel = propertiesSnapshot.hasError
            ? 'Property portfolio unavailable'
            : propertiesSnapshot.connectionState == ConnectionState.waiting &&
                  !propertiesSnapshot.hasData
            ? 'Loading portfolio'
            : 'Portfolio · ${propertiesSnapshot.data?.docs.length ?? 0} '
                  'properties';
        return Scaffold(
          backgroundColor: OfferentlyDashboardColors.background,
          appBar: AppBar(
            toolbarHeight: 66,
            elevation: 0,
            scrolledUnderElevation: 0,
            backgroundColor: OfferentlyDashboardColors.background,
            surfaceTintColor: Colors.transparent,
            foregroundColor: OfferentlyDashboardColors.primary,
            titleSpacing: 16,
            title: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: OfferentlyDashboardColors.primaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  alignment: Alignment.center,
                  child: const Icon(
                    Icons.real_estate_agent_outlined,
                    size: 23,
                    color: OfferentlyDashboardColors.surface,
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        'Rently',
                        style: offerentlyDashboardTextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                          color: OfferentlyDashboardColors.primary,
                        ),
                      ),
                      Text(
                        portfolioLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: offerentlyDashboardTextStyle(
                          fontSize: 11,
                          color: OfferentlyDashboardColors.muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            actions: [
              PopupMenuButton<String>(
                tooltip: 'Account actions',
                icon: const Icon(Icons.more_vert),
                onSelected: (value) {
                  if (value == 'profile') setState(() => _currentIndex = 4);
                  if (value == 'signout') AuthService().signOut();
                },
                itemBuilder: (context) => const [
                  PopupMenuItem(value: 'profile', child: Text('Profile')),
                  PopupMenuItem(value: 'signout', child: Text('Sign out')),
                ],
              ),
              const SizedBox(width: 8),
            ],
          ),
          body: switch (_currentIndex) {
            0 => _buildDashboardTab(),
            1 => _buildPropertiesTab(propertiesSnapshot),
            2 => _buildJoinRequestsTab(propertiesSnapshot),
            3 => LandlordBillingScreen(
              monthlyBillingRepository: _propertyService,
              paymentReviewRepository: _paymentReviewRepository,
              securityDepositRepository: _securityDepositRepository,
              initialTabIndex: _billingTabIndex,
              onTabChanged: (index) {
                if (_billingTabIndex != index) {
                  setState(() => _billingTabIndex = index);
                }
              },
            ),
            4 => _buildProfileTab(),
            6 => LandlordSecurityDepositScreen(
              repository: _securityDepositRepository,
            ),
            _ => LandlordPaymentHistoryScreen(
              repository: _paymentHistoryRepository,
            ),
          },
          floatingActionButton: _currentIndex == 1
              ? FloatingActionButton.extended(
                  key: const Key('properties-add-property-fab'),
                  onPressed: _showAddPropertyScreen,
                  backgroundColor: OfferentlyDashboardColors.secondary,
                  foregroundColor: OfferentlyDashboardColors.surface,
                  icon: const Icon(Icons.add),
                  label: const Text('Add Property'),
                )
              : null,
          bottomNavigationBar: OfferentlyDashboardNavigationBar(
            selectedIndex: _currentIndex < 5 ? _currentIndex : 4,
            items: const [
              OfferentlyDashboardNavItem(
                icon: Icons.dashboard_outlined,
                label: 'Home',
              ),
              OfferentlyDashboardNavItem(
                icon: Icons.apartment_outlined,
                label: 'Properties',
              ),
              OfferentlyDashboardNavItem(
                icon: Icons.groups_outlined,
                label: 'Tenants',
              ),
              OfferentlyDashboardNavItem(
                icon: Icons.receipt_long_outlined,
                label: 'Billing',
              ),
              OfferentlyDashboardNavItem(
                icon: Icons.person_outline,
                label: 'Profile',
              ),
            ],
            onSelected: (index) => setState(() => _currentIndex = index),
          ),
        );
      },
    );
  }
}

class _LandlordPropertyTile extends StatelessWidget {
  const _LandlordPropertyTile({
    required this.name,
    required this.address,
    required this.propertyType,
    required this.photoUrl,
    required this.amenities,
    required this.unitCount,
    required this.occupiedUnits,
    required this.monthlyRentPaise,
    required this.onTap,
    required this.onManage,
  });

  final String name;
  final String address;
  final String propertyType;
  final String? photoUrl;
  final List<String> amenities;
  final int? unitCount;
  final int? occupiedUnits;
  final int? monthlyRentPaise;
  final VoidCallback onTap;
  final VoidCallback onManage;

  @override
  Widget build(BuildContext context) {
    return OfferentlyDashboardCard(
      padding: EdgeInsets.zero,
      borderRadius: 16,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox(
                    width: 96,
                    height: 104,
                    child: photoUrl == null || photoUrl!.isEmpty
                        ? Container(
                            color: OfferentlyDashboardColors.surfaceContainer,
                            child: const Icon(
                              Icons.apartment_outlined,
                              size: 38,
                              color: OfferentlyDashboardColors.secondary,
                            ),
                          )
                        : Image.network(
                            photoUrl!,
                            fit: BoxFit.cover,
                            errorBuilder: (context, error, stackTrace) =>
                                Container(
                                  color: OfferentlyDashboardColors
                                      .surfaceContainer,
                                  child: const Icon(
                                    Icons.apartment_outlined,
                                    size: 38,
                                    color: OfferentlyDashboardColors.secondary,
                                  ),
                                ),
                          ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: _PropertyTag(
                              label: propertyType.isEmpty
                                  ? 'Property'
                                  : propertyType,
                              background: OfferentlyDashboardColors.surfaceLow,
                              foreground: OfferentlyDashboardColors.primary,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: _PropertyTag(
                              label: unitCount == null
                                  ? 'Loading'
                                  : unitCount == 0
                                  ? 'No units'
                                  : occupiedUnits == unitCount
                                  ? 'Full'
                                  : '$occupiedUnits/$unitCount Occupied',
                              background:
                                  OfferentlyDashboardColors.successBackground,
                              foreground: OfferentlyDashboardColors.successText,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: offerentlyDashboardTextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: OfferentlyDashboardColors.primary,
                        ),
                      ),
                      if (address.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Row(
                          children: [
                            const Icon(
                              Icons.location_on_outlined,
                              size: 16,
                              color: OfferentlyDashboardColors.secondary,
                            ),
                            const SizedBox(width: 3),
                            Expanded(
                              child: Text(
                                address,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: offerentlyDashboardTextStyle(
                                  fontSize: 12,
                                  color: OfferentlyDashboardColors.muted,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          Container(
            color: OfferentlyDashboardColors.surfaceLow.withValues(alpha: 0.7),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Expanded(
                  flex: 2,
                  child: _PropertyCardValue(
                    label: 'UNITS',
                    value: unitCount == null
                        ? '…'
                        : '$unitCount ${unitCount == 1 ? 'Unit' : 'Units'}',
                  ),
                ),
                Expanded(
                  flex: 3,
                  child: _PropertyCardValue(
                    label: 'MONTHLY RENT',
                    value: monthlyRentPaise == null
                        ? '—'
                        : formatPaise(monthlyRentPaise!),
                    monospace: true,
                  ),
                ),
                TextButton(
                  key: const Key('property-manage-button'),
                  onPressed: onManage,
                  style: TextButton.styleFrom(
                    foregroundColor: OfferentlyDashboardColors.primary,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('Manage'),
                      SizedBox(width: 3),
                      Icon(Icons.chevron_right, size: 20),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (amenities.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Wrap(
                spacing: 12,
                runSpacing: 6,
                children: [
                  for (final amenity in amenities.take(3))
                    _PropertyAmenityLabel(label: amenity),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _PropertyDataNotice extends StatelessWidget {
  const _PropertyDataNotice({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: OfferentlyDashboardColors.warningBackground,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          message,
          style: offerentlyDashboardTextStyle(
            fontSize: 12,
            color: OfferentlyDashboardColors.warningText,
          ),
        ),
      ),
    );
  }
}

class _LandlordPortfolioMetric extends StatelessWidget {
  const _LandlordPortfolioMetric({
    required this.label,
    required this.value,
    this.valueColor = OfferentlyDashboardColors.primary,
  });

  final String label;
  final String value;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 82),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 12),
      decoration: offerentlyDashboardCardDecoration(
        color: OfferentlyDashboardColors.surface,
        radius: 15,
        borderColor: OfferentlyDashboardColors.outlineVariant.withValues(
          alpha: 0.45,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: offerentlyDashboardTextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: OfferentlyDashboardColors.muted,
              monospace: true,
              letterSpacing: 0.7,
            ),
          ),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: offerentlyDashboardTextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w700,
              color: valueColor,
            ),
          ),
        ],
      ),
    );
  }
}

class _PropertyTag extends StatelessWidget {
  const _PropertyTag({
    required this.label,
    required this.background,
    required this.foreground,
  });

  final String label;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: offerentlyDashboardTextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: foreground,
          monospace: true,
        ),
      ),
    );
  }
}

class _PropertyCardValue extends StatelessWidget {
  const _PropertyCardValue({
    required this.label,
    required this.value,
    this.monospace = false,
  });

  final String label;
  final String value;
  final bool monospace;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: offerentlyDashboardTextStyle(
            fontSize: 10,
            color: OfferentlyDashboardColors.muted,
            monospace: true,
            letterSpacing: 0.5,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: offerentlyDashboardTextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: OfferentlyDashboardColors.primary,
            monospace: monospace,
          ),
        ),
      ],
    );
  }
}

class _PropertyAmenityLabel extends StatelessWidget {
  const _PropertyAmenityLabel({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final normalized = label.toLowerCase();
    final icon = normalized.contains('park')
        ? Icons.local_parking
        : normalized.contains('lift')
        ? Icons.elevator_outlined
        : normalized.contains('water')
        ? Icons.water_drop_outlined
        : normalized.contains('power')
        ? Icons.bolt_outlined
        : normalized.contains('security')
        ? Icons.shield_outlined
        : normalized.contains('wi-fi')
        ? Icons.wifi
        : Icons.check_circle_outline;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: OfferentlyDashboardColors.muted),
        const SizedBox(width: 4),
        Text(
          label,
          style: offerentlyDashboardTextStyle(
            fontSize: 11,
            color: OfferentlyDashboardColors.muted,
          ),
        ),
      ],
    );
  }
}

class _LandlordProfileAction extends StatelessWidget {
  const _LandlordProfileAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.isDestructive = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool isDestructive;

  @override
  Widget build(BuildContext context) {
    final foreground = isDestructive
        ? OfferentlyDashboardColors.errorText
        : OfferentlyDashboardColors.primary;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: OfferentlyDashboardCard(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        onTap: onTap,
        child: Row(
          children: [
            Icon(icon, size: 20, color: foreground),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                style: offerentlyDashboardTextStyle(
                  fontWeight: FontWeight.w600,
                  color: foreground,
                ),
              ),
            ),
            const Icon(
              Icons.chevron_right,
              color: OfferentlyDashboardColors.outline,
            ),
          ],
        ),
      ),
    );
  }
}
