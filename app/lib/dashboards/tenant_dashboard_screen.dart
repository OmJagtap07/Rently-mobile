import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../auth/auth_service.dart';
import '../design_system/rently_components.dart';
import '../design_system/rently_currency.dart';
import '../design_system/rently_brand_mark.dart';

import '../models/property_address.dart';
import '../services/landlord_payment_profile_repository.dart';
import '../services/monthly_billing_repository.dart';
import '../services/property_service.dart';
import '../services/security_deposit_repository.dart';
import '../services/tenant_billing_repository.dart';
import '../services/tenant_payment_history_repository.dart';
import 'offerently_dashboard_design.dart';
import 'tenant/tenant_billing_screen.dart';
import 'tenant/tenant_my_rent_screen.dart';
import 'tenant/tenant_repair_screen.dart';
import 'tenant/tenant_rent_payment_screen.dart';
import 'tenant/tenant_security_deposit_screen.dart';
import 'tenant/tenant_join_application_screens.dart';

class PendingJoinRequestAvailabilityMessage extends StatelessWidget {
  final Stream<bool> availabilityStream;

  const PendingJoinRequestAvailabilityMessage({
    super.key,
    required this.availabilityStream,
  });

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<bool>(
      stream: availabilityStream,
      builder: (context, snapshot) {
        final message = snapshot.hasError
            ? 'Could not check unit availability. Your request is still pending.'
            : snapshot.data == null
            ? 'Checking unit availability...'
            : snapshot.data!
            ? 'Your request is pending landlord approval. A unit will be '
                  'assigned if your request is accepted.'
            : "All units are currently rented out. Your request is still "
                  "pending. We'll assign you a unit when one becomes available.";
        return Text(message, style: const TextStyle(fontSize: 13));
      },
    );
  }
}

class TenantPreviousLeaseHistorySection extends StatelessWidget {
  final String tenantId;
  final Stream<List<Map<String, dynamic>>> leasesStream;

  const TenantPreviousLeaseHistorySection({
    super.key,
    required this.tenantId,
    required this.leasesStream,
  });

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: leasesStream,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          );
        }

        if (snapshot.hasError) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text('Unable to load previous leases.'),
          );
        }

        final previousLeases =
            snapshot.data?.where((data) {
              return data['tenantId'] == tenantId && data['status'] == 'ended';
            }).toList() ??
            [];

        if (previousLeases.isEmpty) return const SizedBox.shrink();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 24),
            const Text(
              'Previous Leases',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            ...previousLeases.map((data) {
              final rentPaise = (data['currentBaseRent'] as num?)?.toInt() ?? 0;
              final rentRupees = (rentPaise / 100).toStringAsFixed(0);
              final propertyName = data['propertyName'] ?? 'Property';
              final roomNumber = data['roomNumber'] ?? 'Not specified';
              final joiningDate = data['joiningDate'] ?? 'Unknown';
              final endDate = data['endDate'] ?? 'Unknown';

              return Card(
                child: ListTile(
                  leading: const CircleAvatar(child: Icon(Icons.history)),
                  title: Text(
                    propertyName.toString(),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Room $roomNumber'),
                      Text('Joined: $joiningDate'),
                      Text('Ended: $endDate'),
                      Text('Base Rent: ₹$rentRupees / month'),
                    ],
                  ),
                ),
              );
            }),
          ],
        );
      },
    );
  }
}

class TenantActiveTenancyContent extends StatelessWidget {
  final List<Widget> activeLeaseChildren;
  final String tenantId;
  final Stream<List<Map<String, dynamic>>> leasesStream;

  const TenantActiveTenancyContent({
    super.key,
    required this.activeLeaseChildren,
    required this.tenantId,
    required this.leasesStream,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...activeLeaseChildren,
        TenantPreviousLeaseHistorySection(
          tenantId: tenantId,
          leasesStream: leasesStream,
        ),
      ],
    );
  }
}

class TenantDashboardScreen extends StatefulWidget {
  const TenantDashboardScreen({
    this.initialJoinCode,
    this.onJoinCodeConsumed,
    super.key,
  });

  final String? initialJoinCode;
  final ValueChanged<String>? onJoinCodeConsumed;

  @override
  State<TenantDashboardScreen> createState() => _TenantDashboardScreenState();
}

class _TenantDashboardScreenState extends State<TenantDashboardScreen> {
  final PropertyService _propertyService = PropertyService();
  final String? _uid = FirebaseAuth.instance.currentUser?.uid;
  final TenantBillingRepository _billingRepository =
      FirestoreTenantBillingRepository();
  final TenantPaymentHistoryRepository _paymentHistoryRepository =
      FirestoreTenantPaymentHistoryRepository();
  final SecurityDepositRepository _securityDepositRepository =
      FirebaseSecurityDepositRepository();
  final LandlordPaymentProfileRepository _landlordPaymentProfileRepository =
      FirebaseLandlordPaymentProfileRepository();

  late Stream<List<TenantRentBill>> _tenantBills;
  late Stream<List<TenantPaymentHistoryEntry>> _tenantPayments;
  late Stream<List<Map<String, dynamic>>> _tenantLeases;
  String? _cachedLeaseId;
  Future<DocumentSnapshot<Map<String, dynamic>>>? _activeLeaseFuture;
  String? _cachedLeaseDetailsKey;
  Future<List<DocumentSnapshot<Map<String, dynamic>>>>? _leaseDetailsFuture;
  String? _cachedSecurityDepositLeaseId;
  Stream<SecurityDepositSummary?>? _securityDepositStream;
  String? _cachedSecurityDepositAttemptsLeaseId;
  Stream<List<SecurityDepositAttempt>>? _securityDepositAttemptsStream;
  String? _cachedLandlordContactPropertyId;
  Future<String>? _landlordContactFuture;
  int _selectedDashboardNavIndex = 0;

  void _returnToTenantHome() {
    if (!mounted) return;
    setState(() => _selectedDashboardNavIndex = 0);
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  @override
  void initState() {
    super.initState();
    _watchTenantData();
  }

  void _watchTenantData() {
    _tenantBills = _billingRepository.watchTenantBills();
    _tenantPayments = _paymentHistoryRepository.watchTenantPayments();
    _tenantLeases = _propertyService.getTenantLeasesStream().map(
      (snapshot) => snapshot.docs.map((lease) => lease.data()).toList(),
    );
  }

  void _retryTenantData() {
    setState(_watchTenantData);
  }

  Future<DocumentSnapshot<Map<String, dynamic>>> _leaseFutureFor(String id) {
    if (_cachedLeaseId != id || _activeLeaseFuture == null) {
      _cachedLeaseId = id;
      _activeLeaseFuture = _propertyService.getLease(id);
      _cachedLeaseDetailsKey = null;
      _leaseDetailsFuture = null;
    }
    return _activeLeaseFuture!;
  }

  Future<List<DocumentSnapshot<Map<String, dynamic>>>> _leaseDetailsFor(
    String propertyId,
    String unitId,
  ) {
    final key = '$propertyId|$unitId';
    if (_cachedLeaseDetailsKey != key || _leaseDetailsFuture == null) {
      _cachedLeaseDetailsKey = key;
      _leaseDetailsFuture = Future.wait([
        _propertyService.getProperty(propertyId),
        _propertyService.getUnit(unitId),
      ]);
    }
    return _leaseDetailsFuture!;
  }

  Stream<SecurityDepositSummary?> _securityDepositStreamFor(String leaseId) {
    if (_cachedSecurityDepositLeaseId != leaseId ||
        _securityDepositStream == null) {
      _cachedSecurityDepositLeaseId = leaseId;
      _securityDepositStream = _securityDepositRepository.watchDeposit(leaseId);
    }
    return _securityDepositStream!;
  }

  Stream<List<SecurityDepositAttempt>> _securityDepositAttemptsStreamFor(
    String leaseId,
  ) {
    if (_cachedSecurityDepositAttemptsLeaseId != leaseId ||
        _securityDepositAttemptsStream == null) {
      _cachedSecurityDepositAttemptsLeaseId = leaseId;
      _securityDepositAttemptsStream = _securityDepositRepository
          .watchTenantAttempts(leaseId);
    }
    return _securityDepositAttemptsStream!;
  }

  Future<String> _landlordContactFutureFor(String propertyId) {
    if (_cachedLandlordContactPropertyId != propertyId ||
        _landlordContactFuture == null) {
      _cachedLandlordContactPropertyId = propertyId;
      _landlordContactFuture = _landlordPaymentProfileRepository
          .fetchLandlordContactForTenant(propertyId);
    }
    return _landlordContactFuture!;
  }

  Future<void> _contactLandlord(String phone) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.call_outlined),
              title: const Text('Call landlord'),
              onTap: () => Navigator.pop(context, 'call'),
            ),
            ListTile(
              leading: const Icon(Icons.chat_outlined),
              title: const Text('WhatsApp landlord'),
              onTap: () => Navigator.pop(context, 'whatsapp'),
            ),
          ],
        ),
      ),
    );
    if (action == null || !mounted) return;

    final digits = phone.replaceAll(RegExp(r'\D'), '');
    final whatsappNumber = digits.length == 10 ? '91$digits' : digits;
    final uri = action == 'call'
        ? Uri(scheme: 'tel', path: phone)
        : Uri.https('wa.me', '/$whatsappNumber');
    try {
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!mounted || launched) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            action == 'call'
                ? 'Could not open the phone app.'
                : 'Could not open WhatsApp.',
          ),
        ),
      );
    } on PlatformException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not contact the landlord: ${error.message}'),
        ),
      );
    }
  }

  // ───────────────────────── ACTIVE TENANCY CARD ─────────────────────────

  Widget _buildActiveTenancyCard(
    String activeLeaseId,
    Map<String, dynamic> userData,
  ) {
    return FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      future: _leaseFutureFor(activeLeaseId),
      builder: (context, leaseSnap) {
        if (leaseSnap.hasError) {
          return RentlyErrorState(
            message: 'Unable to load your active lease: ${leaseSnap.error}',
            onRetry: () => setState(() {
              _cachedLeaseId = null;
              _activeLeaseFuture = null;
            }),
          );
        }
        if (leaseSnap.connectionState == ConnectionState.waiting) {
          return const RentlyLoadingState(message: 'Loading your lease');
        }

        final leaseData = leaseSnap.data?.data();
        if (leaseData == null || leaseData['status'] != 'active') {
          return RentlyErrorState(
            message: 'Your active lease details are unavailable.',
            onRetry: () => setState(() {
              _cachedLeaseId = null;
              _activeLeaseFuture = null;
            }),
          );
        }

        final propertyId = leaseData['propertyId'];
        final unitId = leaseData['unitId'];
        final rentDueDay = rentDueDayFromLeaseData(leaseData);
        if (rentDueDay == null) {
          return RentlyErrorState(
            message: 'Your lease has an invalid monthly rent due date.',
            onRetry: () => setState(() {
              _cachedLeaseId = null;
              _activeLeaseFuture = null;
            }),
          );
        }
        if (propertyId is! String ||
            propertyId.isEmpty ||
            unitId is! String ||
            unitId.isEmpty) {
          return RentlyErrorState(
            message: 'Your lease is missing its property or unit details.',
            onRetry: () => setState(() {
              _cachedLeaseId = null;
              _activeLeaseFuture = null;
            }),
          );
        }

        return FutureBuilder<List<DocumentSnapshot<Map<String, dynamic>>>>(
          future: _leaseDetailsFor(propertyId, unitId),
          builder: (context, detailsSnap) {
            if (detailsSnap.hasError) {
              return RentlyErrorState(
                message:
                    'Unable to load property details: ${detailsSnap.error}',
                onRetry: () => setState(() {
                  _cachedLeaseDetailsKey = null;
                  _leaseDetailsFuture = null;
                }),
              );
            }
            if (detailsSnap.connectionState == ConnectionState.waiting) {
              return const RentlyLoadingState(
                message: 'Loading your property details',
              );
            }

            final propData = detailsSnap.data?[0].data();
            final unitData = detailsSnap.data?[1].data();
            if (propData == null || unitData == null) {
              return RentlyErrorState(
                message: 'Your property or unit record could not be found.',
                onRetry: () => setState(() {
                  _cachedLeaseDetailsKey = null;
                  _leaseDetailsFuture = null;
                }),
              );
            }
            final propertyName = propData['name'];
            final roomNumber = unitData['roomNumber'];
            if (propertyName is! String ||
                propertyName.trim().isEmpty ||
                roomNumber is! String ||
                roomNumber.trim().isEmpty) {
              return RentlyErrorState(
                message: 'Your property or unit record is incomplete.',
                onRetry: () => setState(() {
                  _cachedLeaseDetailsKey = null;
                  _leaseDetailsFuture = null;
                }),
              );
            }

            return StreamBuilder<List<TenantRentBill>>(
              stream: _tenantBills,
              builder: (context, billsSnap) {
                if (billsSnap.connectionState == ConnectionState.waiting) {
                  return const RentlyLoadingState(
                    message: 'Loading your rent bills',
                  );
                }
                final bills = billsSnap.data ?? const <TenantRentBill>[];
                final currentBill = billsSnap.hasError
                    ? null
                    : _selectTenantBill(bills, propertyId);
                return StreamBuilder<List<TenantPaymentHistoryEntry>>(
                  stream: _tenantPayments,
                  builder: (context, paymentsSnap) {
                    if (paymentsSnap.connectionState ==
                        ConnectionState.waiting) {
                      return const RentlyLoadingState(
                        message: 'Loading your payment activity',
                      );
                    }
                    return StreamBuilder<SecurityDepositSummary?>(
                      stream: _securityDepositStreamFor(activeLeaseId),
                      builder: (context, depositSnap) {
                        return StreamBuilder<List<SecurityDepositAttempt>>(
                          stream: _securityDepositAttemptsStreamFor(
                            activeLeaseId,
                          ),
                          builder: (context, attemptsSnap) {
                            return FutureBuilder<String>(
                              future: _landlordContactFutureFor(propertyId),
                              builder: (context, profileSnap) {
                                final contactPhone = profileSnap.data ?? '';
                                return TenantDashboardOverview(
                                  tenantId: _uid!,
                                  tenantName: _tenantName(userData),
                                  propertyName: propertyName.trim(),
                                  propertyAddress: displayPropertyAddress(
                                    propData,
                                  ),
                                  roomNumber: roomNumber.trim(),
                                  joiningDate:
                                      leaseData['joiningDate'] is String
                                      ? leaseData['joiningDate'] as String
                                      : null,
                                  rentDueDay: rentDueDay,
                                  currentBill: currentBill,
                                  payments:
                                      paymentsSnap.data ??
                                      const <TenantPaymentHistoryEntry>[],
                                  leasesStream: _tenantLeases,
                                  securityDeposit: depositSnap.data,
                                  latestSecurityDepositAttempt:
                                      attemptsSnap.data?.isNotEmpty == true
                                      ? attemptsSnap.data!.first
                                      : null,
                                  securityDepositError: depositSnap.hasError
                                      ? depositSnap.error.toString()
                                      : null,
                                  securityDepositAttemptsError:
                                      attemptsSnap.hasError
                                      ? attemptsSnap.error.toString()
                                      : null,
                                  landlordContactPhone: contactPhone,
                                  landlordContactError: profileSnap.hasError
                                      ? profileSnap.error.toString()
                                      : null,
                                  billsError: billsSnap.hasError
                                      ? billsSnap.error.toString()
                                      : null,
                                  paymentsError: paymentsSnap.hasError
                                      ? paymentsSnap.error.toString()
                                      : null,
                                  onRefresh: _refreshTenantData,
                                  onRetryBills: _retryTenantData,
                                  onRetryPayments: _retryTenantData,
                                  onRetrySecurityDeposit: () {
                                    setState(() {
                                      _cachedSecurityDepositLeaseId = null;
                                      _securityDepositStream = null;
                                      _cachedSecurityDepositAttemptsLeaseId =
                                          null;
                                      _securityDepositAttemptsStream = null;
                                    });
                                  },
                                  onRetryLandlordContact: () {
                                    setState(() {
                                      _cachedLandlordContactPropertyId = null;
                                      _landlordContactFuture = null;
                                    });
                                  },
                                  onContactLandlord: contactPhone.isEmpty
                                      ? null
                                      : () => _contactLandlord(contactPhone),
                                  onOpenBill: _openBillDetails,
                                  onReuploadRentProof: _openRentPaymentProof,
                                  onOpenPaymentHistory: _openPaymentHistory,
                                  onOpenSecurityDeposit: () =>
                                      _openSecurityDeposit(activeLeaseId),
                                  onPaySecurityDeposit: (amountPaise) =>
                                      _openSecurityDeposit(
                                        activeLeaseId,
                                        initialAmountPaise: amountPaise,
                                      ),
                                  onReuploadSecurityDepositProof: () =>
                                      _openSecurityDeposit(
                                        activeLeaseId,
                                        openProofUploadOnStart: true,
                                      ),
                                );
                              },
                            );
                          },
                        );
                      },
                    );
                  },
                );
              },
            );
          },
        );
      },
    );
  }

  // ───────────────────────── NO ACTIVE TENANCY VIEW ─────────────────────────

  Widget _buildNoTenancyView(Map<String, dynamic> userData) {
    final fullName = userData['fullName'] is String
        ? (userData['fullName'] as String).trim()
        : FirebaseAuth.instance.currentUser?.displayName?.trim() ?? '';
    final phone = userData['phone'] is String
        ? (userData['phone'] as String).trim()
        : '';
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TenantJoinPropertyScreen(
            initialTenantName: fullName,
            initialTenantPhone: phone,
            initialJoinCode: widget.initialJoinCode,
            onInitialJoinCodeApplied: widget.onJoinCodeConsumed,
            resolveProperty: _propertyService.resolveJoinCode,
            submitApplication: (propertyId, application) =>
                _propertyService.submitJoinRequest(
                  propertyId: propertyId,
                  application: application,
                ),
          ),
          const SizedBox(height: 24),
          const Text(
            'Your Submitted Applications',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 12),
          // Applications Stream
          StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: _propertyService.getTenantJoinRequestsStream(),
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }

              final requests = snapshot.data?.docs ?? [];
              if (requests.isEmpty) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24.0),
                    child: Text(
                      'You have not submitted any join requests yet.',
                      style: TextStyle(color: Colors.grey.shade600),
                    ),
                  ),
                );
              }

              return ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: requests.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final data = requests[index].data();
                  final propertyName = data['propertyName'] ?? 'Property';
                  final status = data['status'] ?? 'pending';
                  final propertyId = data['propertyId'] as String?;

                  Color badgeColor;
                  Color textColor;
                  String label;

                  if (status == 'accepted') {
                    badgeColor = Colors.green.shade100;
                    textColor = Colors.green.shade900;
                    label = 'Accepted';
                  } else if (status == 'rejected') {
                    badgeColor = Colors.red.shade100;
                    textColor = Colors.red.shade900;
                    label = 'Declined';
                  } else {
                    badgeColor = Colors.amber.shade100;
                    textColor = Colors.amber.shade900;
                    label = 'Pending Review';
                  }

                  return Card(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: ListTile(
                      leading: const CircleAvatar(child: Icon(Icons.apartment)),
                      title: Text(
                        propertyName,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Status: $label'),
                          if (status == 'pending') ...[
                            const SizedBox(height: 4),
                            if (propertyId != null && propertyId.isNotEmpty)
                              PendingJoinRequestAvailabilityMessage(
                                availabilityStream: _propertyService
                                    .watchPendingRequestAvailability(
                                      propertyId,
                                    ),
                              )
                            else
                              const Text(
                                'Could not check unit availability. '
                                'Your request is still pending.',
                                style: TextStyle(fontSize: 13),
                              ),
                          ],
                        ],
                      ),
                      trailing: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: badgeColor,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          label,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: textColor,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          ),
          TenantPreviousLeaseHistorySection(
            tenantId: _uid!,
            leasesStream: _tenantLeases,
          ),
        ],
      ),
    );
  }

  Future<_TenantAreaViewData>? _tenantAreaFuture;

  Future<void> _refreshTenantData() async {
    setState(() {
      _watchTenantData();
      _cachedLeaseId = null;
      _activeLeaseFuture = null;
      _cachedLeaseDetailsKey = null;
      _leaseDetailsFuture = null;
      _cachedSecurityDepositLeaseId = null;
      _securityDepositStream = null;
      _tenantAreaFuture = null;
    });
  }

  Future<_TenantAreaViewData> _loadTenantAreaData() async {
    final details = await _loadTenantLeaseScreenDetails();
    var phone = '';
    var contactError = '';
    try {
      phone = await _landlordContactFutureFor(details.propertyId);
    } on Exception catch (error) {
      contactError = error.toString();
    }
    return _TenantAreaViewData(
      details: details,
      phone: phone,
      contactError: contactError,
    );
  }

  Widget _buildTenantAreaTab({required bool repair}) {
    final title = repair ? 'Repair' : 'My Rent';
    return FutureBuilder<_TenantAreaViewData>(
      future: _tenantAreaFuture ??= _loadTenantAreaData(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return Scaffold(
            backgroundColor: OfferentlyDashboardColors.background,
            appBar: AppBar(
              automaticallyImplyLeading: false,
              backgroundColor: OfferentlyDashboardColors.surfaceLow,
              title: Text(title),
            ),
            body: RentlyLoadingState(
              message: repair
                  ? 'Loading repair details'
                  : 'Loading rent details',
            ),
          );
        }
        if (snapshot.hasError) {
          return Scaffold(
            backgroundColor: OfferentlyDashboardColors.background,
            appBar: AppBar(
              automaticallyImplyLeading: false,
              backgroundColor: OfferentlyDashboardColors.surfaceLow,
              title: Text(title),
            ),
            body: RentlyErrorState(
              message: 'Could not open this page: ${snapshot.error}',
              onRetry: () => setState(() {
                _tenantAreaFuture = _loadTenantAreaData();
              }),
            ),
          );
        }
        final data = snapshot.data!;
        final details = data.details;
        return repair
            ? TenantRepairScreen(
                propertyName: details.propertyName,
                unitLabel: details.unitLabel,
                landlordName: details.landlordName,
                phone: data.phone,
                contactError: data.contactError,
                address: details.address,
                embedded: true,
                onCall: () =>
                    _launchLandlordContact(data.phone, whatsapp: false),
                onWhatsApp: () =>
                    _launchLandlordContact(data.phone, whatsapp: true),
              )
            : TenantMyRentScreen(
                propertyName: details.propertyName,
                unitLabel: details.unitLabel,
                address: details.address,
                joiningDate: details.joiningDate,
                monthlyRentPaise: details.monthlyRentPaise,
                rentDueDay: details.rentDueDay,
                landlordName: details.landlordName,
                tenantName: details.tenantName,
                landlordPhone: data.phone,
                landlordContactError: data.contactError,
                securityDeposit: details.securityDeposit,
                securityDepositError: details.securityDepositError,
                billingRepository: _billingRepository,
                paymentHistoryRepository: _paymentHistoryRepository,
                embedded: true,
              );
      },
    );
  }

  Future<_TenantLeaseScreenDetails> _loadTenantLeaseScreenDetails() async {
    final tenantId = _uid;
    if (tenantId == null || tenantId.isEmpty) {
      throw StateError('Sign in to view your tenancy details.');
    }
    final userSnapshot = await FirebaseFirestore.instance
        .collection('users')
        .doc(tenantId)
        .get();
    final leaseId = userSnapshot.data()?['activeLeaseId'];
    if (leaseId is! String || leaseId.trim().isEmpty) {
      throw StateError('You do not have an active tenancy yet.');
    }
    final leaseSnapshot = await _propertyService.getLease(leaseId);
    final lease = leaseSnapshot.data();
    if (lease == null || lease['status'] != 'active') {
      throw StateError('Your active lease details are unavailable.');
    }
    final propertyId = lease['propertyId'];
    final unitId = lease['unitId'];
    final dueDay = rentDueDayFromLeaseData(lease);
    final rent = lease['currentBaseRent'];
    if (propertyId is! String ||
        propertyId.isEmpty ||
        unitId is! String ||
        unitId.isEmpty) {
      throw const FormatException(
        'Your lease property details are incomplete.',
      );
    }
    final records = await _leaseDetailsFor(propertyId, unitId);
    final property = records[0].data();
    final unit = records[1].data();
    final propertyName = property?['name'];
    final unitName = unit?['roomNumber'];
    if (propertyName is! String ||
        propertyName.trim().isEmpty ||
        unitName is! String ||
        unitName.trim().isEmpty) {
      throw const FormatException('Your property or unit details are missing.');
    }
    final landlordNameValue =
        lease['landlordName'] ?? property?['landlordName'];
    final profileName = userSnapshot.data()?['fullName'];
    final authUser = FirebaseAuth.instance.currentUser;
    final tenantName = profileName is String && profileName.trim().isNotEmpty
        ? profileName.trim()
        : authUser?.displayName?.trim().isNotEmpty == true
        ? authUser!.displayName!.trim()
        : authUser?.email ?? '';
    SecurityDepositSummary? deposit;
    String? depositError;
    try {
      deposit = await _securityDepositRepository.watchDeposit(leaseId).first;
    } on Exception catch (error) {
      depositError = error.toString();
    }
    return _TenantLeaseScreenDetails(
      propertyId: propertyId,
      propertyName: propertyName.trim(),
      unitLabel: unitName.trim(),
      address: displayPropertyAddress(property ?? const {}),
      joiningDate: lease['joiningDate'] is String
          ? lease['joiningDate'] as String
          : '',
      monthlyRentPaise: rent is int && rent >= 0 ? rent : null,
      rentDueDay: dueDay,
      landlordName:
          landlordNameValue is String && landlordNameValue.trim().isNotEmpty
          ? landlordNameValue.trim()
          : 'Your landlord',
      tenantName: tenantName,
      securityDeposit: deposit,
      securityDepositError: depositError,
    );
  }

  Future<void> _launchLandlordContact(
    String phone, {
    required bool whatsapp,
  }) async {
    final digits = phone.replaceAll(RegExp(r'\D'), '');
    final whatsappNumber = digits.length == 10 ? '91$digits' : digits;
    final uri = whatsapp
        ? Uri.https('wa.me', '/$whatsappNumber')
        : Uri(scheme: 'tel', path: phone);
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
    } on PlatformException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not contact the landlord: ${error.message}'),
        ),
      );
    }
  }

  void _openBillDetails(TenantRentBill bill) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TenantBillDetailsScreen(
          bill: bill,
          billingRepository: _billingRepository,
        ),
      ),
    );
  }

  void _openRentPaymentProof(TenantRentBill bill) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TenantRentPaymentScreen(
          bill: bill,
          openProofUploadOnStart: true,
          onReturnHome: _returnToTenantHome,
        ),
      ),
    );
  }

  void _openPaymentHistory() {
    if (_selectedDashboardNavIndex != 1) {
      setState(() => _selectedDashboardNavIndex = 1);
    }
  }

  void _openSecurityDeposit(
    String activeLeaseId, {
    int? initialAmountPaise,
    bool openProofUploadOnStart = false,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TenantSecurityDepositScreen(
          leaseId: activeLeaseId,
          initialAmountPaise: initialAmountPaise,
          openProofUploadOnStart: openProofUploadOnStart,
          onReturnHome: _returnToTenantHome,
        ),
      ),
    );
  }

  Widget _buildHomeTab() {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('users')
          .doc(_uid)
          .snapshots(),
      builder: (context, userSnap) {
        if (userSnap.hasError) {
          return RentlyErrorState(
            message: 'Unable to load your account: ${userSnap.error}',
            onRetry: () => setState(() {}),
          );
        }
        if (userSnap.connectionState == ConnectionState.waiting) {
          return const RentlyLoadingState(
            message: 'Loading your tenant account',
          );
        }

        final userData = userSnap.data?.data();
        final leaseIdValue = userData?['activeLeaseId'];
        final activeLeaseId = leaseIdValue is String ? leaseIdValue : null;

        if (activeLeaseId != null && activeLeaseId.isNotEmpty) {
          return _buildActiveTenancyCard(activeLeaseId, userData!);
        }

        return _buildNoTenancyView(userData ?? const <String, dynamic>{});
      },
    );
  }

  Widget _buildTenantProfileTab() {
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
                              user?.displayName ?? 'Tenant profile',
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
                const SizedBox(height: 12),
                OfferentlyDashboardCard(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  child: Column(
                    children: [
                      ListTile(
                        leading: const Icon(
                          Icons.receipt_long_outlined,
                          color: OfferentlyDashboardColors.primary,
                        ),
                        title: Text(
                          'Payment history',
                          style: offerentlyDashboardTextStyle(
                            fontWeight: FontWeight.w600,
                            color: OfferentlyDashboardColors.primary,
                          ),
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: _openPaymentHistory,
                      ),
                      const Divider(height: 1),
                      ListTile(
                        leading: const Icon(
                          Icons.logout,
                          color: OfferentlyDashboardColors.errorText,
                        ),
                        title: Text(
                          'Sign out',
                          style: offerentlyDashboardTextStyle(
                            fontWeight: FontWeight.w600,
                            color: OfferentlyDashboardColors.errorText,
                          ),
                        ),
                        onTap: () => AuthService().signOut(),
                      ),
                    ],
                  ),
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
    if (_uid == null) {
      return const Scaffold(
        body: RentlyEmptyState(
          title: 'Sign in required',
          message: 'Sign in to view your rental dashboard.',
          icon: Icons.lock_outline,
        ),
      );
    }

    final showMainAppBar =
        _selectedDashboardNavIndex != 1 && _selectedDashboardNavIndex != 2;

    return PopScope(
      canPop: _selectedDashboardNavIndex == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selectedDashboardNavIndex != 0) {
          setState(() => _selectedDashboardNavIndex = 0);
        }
      },
      child: Scaffold(
        backgroundColor: OfferentlyDashboardColors.background,
        appBar: showMainAppBar
            ? AppBar(
                toolbarHeight: 64,
                elevation: 0,
                scrolledUnderElevation: 0,
                backgroundColor: OfferentlyDashboardColors.background,
                surfaceTintColor: Colors.transparent,
                foregroundColor: OfferentlyDashboardColors.primary,
                titleSpacing: 16,
                title: Row(
                  children: [
                    const RentlyBrandMark(size: 34, borderRadius: 10),
                    const SizedBox(width: 9),
                    Text(
                      'Rently',
                      style: offerentlyDashboardTextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: OfferentlyDashboardColors.primary,
                      ),
                    ),
                  ],
                ),
                actions: [
                  PopupMenuButton<String>(
                    tooltip: 'Account actions',
                    icon: const Icon(Icons.more_vert),
                    onSelected: (value) {
                      if (value == 'profile') {
                        setState(() => _selectedDashboardNavIndex = 4);
                      }
                      if (value == 'payments') _openPaymentHistory();
                    },
                    itemBuilder: (context) => const [
                      PopupMenuItem(value: 'profile', child: Text('Profile')),
                      PopupMenuItem(
                        value: 'payments',
                        child: Text('Payment history'),
                      ),
                    ],
                  ),
                  const SizedBox(width: 8),
                ],
              )
            : null,
        body: AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          switchInCurve: Curves.easeOut,
          switchOutCurve: Curves.easeIn,
          child: KeyedSubtree(
            key: ValueKey<int>(_selectedDashboardNavIndex),
            child: switch (_selectedDashboardNavIndex) {
              1 => _buildTenantAreaTab(repair: false),
              2 => _buildTenantAreaTab(repair: true),
              4 => _buildTenantProfileTab(),
              _ => _buildHomeTab(),
            },
          ),
        ),
        bottomNavigationBar: OfferentlyDashboardNavigationBar(
          selectedIndex: _selectedDashboardNavIndex,
          items: const [
            OfferentlyDashboardNavItem(
              icon: Icons.dashboard_outlined,
              label: 'Home',
            ),
            OfferentlyDashboardNavItem(
              icon: Icons.receipt_long_outlined,
              label: 'My Rent',
            ),
            OfferentlyDashboardNavItem(
              icon: Icons.build_outlined,
              label: 'Repair',
            ),
            OfferentlyDashboardNavItem(
              icon: Icons.receipt_long_outlined,
              label: 'Documents',
              enabled: false,
            ),
            OfferentlyDashboardNavItem(
              icon: Icons.person_outline,
              label: 'Profile',
            ),
          ],
          onSelected: (index) {
            if (_selectedDashboardNavIndex == index) return;
            setState(() {
              _selectedDashboardNavIndex = index;
              if (index == 1 || index == 2) {
                _tenantAreaFuture ??= _loadTenantAreaData();
              }
            });
          },
        ),
      ),
    );
  }
}

class _TenantAreaViewData {
  const _TenantAreaViewData({
    required this.details,
    required this.phone,
    required this.contactError,
  });

  final _TenantLeaseScreenDetails details;
  final String phone;
  final String contactError;
}

class _TenantLeaseScreenDetails {
  const _TenantLeaseScreenDetails({
    required this.propertyId,
    required this.propertyName,
    required this.unitLabel,
    required this.address,
    required this.joiningDate,
    required this.monthlyRentPaise,
    required this.rentDueDay,
    required this.landlordName,
    required this.tenantName,
    required this.securityDeposit,
    required this.securityDepositError,
  });

  final String propertyId;
  final String propertyName;
  final String unitLabel;
  final String address;
  final String joiningDate;
  final int? monthlyRentPaise;
  final int? rentDueDay;
  final String landlordName;
  final String tenantName;
  final SecurityDepositSummary? securityDeposit;
  final String? securityDepositError;
}

class TenantDashboardOverview extends StatelessWidget {
  const TenantDashboardOverview({
    required this.tenantId,
    required this.tenantName,
    required this.propertyName,
    required this.propertyAddress,
    required this.roomNumber,
    required this.currentBill,
    required this.payments,
    required this.leasesStream,
    required this.onRefresh,
    required this.onRetryBills,
    required this.onRetryPayments,
    required this.onOpenBill,
    required this.onOpenPaymentHistory,
    required this.onOpenSecurityDeposit,
    this.onPaySecurityDeposit,
    this.onRetrySecurityDeposit,
    this.onRetryLandlordContact,
    this.securityDeposit,
    this.latestSecurityDepositAttempt,
    this.securityDepositError,
    this.securityDepositAttemptsError,
    this.landlordContactPhone = '',
    this.landlordContactError,
    this.billsError,
    this.paymentsError,
    this.onReuploadRentProof,
    this.onReuploadSecurityDepositProof,
    this.onContactLandlord,
    this.joiningDate,
    this.rentDueDay,
    super.key,
  });

  final String tenantId;
  final String tenantName;
  final String propertyName;
  final String propertyAddress;
  final String roomNumber;
  final int? rentDueDay;
  final String? joiningDate;
  final TenantRentBill? currentBill;
  final List<TenantPaymentHistoryEntry> payments;
  final Stream<List<Map<String, dynamic>>> leasesStream;
  final Future<void> Function() onRefresh;
  final VoidCallback onRetryBills;
  final VoidCallback onRetryPayments;
  final ValueChanged<TenantRentBill> onOpenBill;
  final VoidCallback onOpenPaymentHistory;
  final VoidCallback onOpenSecurityDeposit;
  final ValueChanged<int>? onPaySecurityDeposit;
  final VoidCallback? onRetrySecurityDeposit;
  final VoidCallback? onRetryLandlordContact;
  final SecurityDepositSummary? securityDeposit;
  final SecurityDepositAttempt? latestSecurityDepositAttempt;
  final String? securityDepositError;
  final String? securityDepositAttemptsError;
  final String landlordContactPhone;
  final String? landlordContactError;
  final String? billsError;
  final String? paymentsError;
  final ValueChanged<TenantRentBill>? onReuploadRentProof;
  final VoidCallback? onReuploadSecurityDepositProof;
  final VoidCallback? onContactLandlord;

  @override
  Widget build(BuildContext context) {
    final billPayment = currentBill == null
        ? null
        : _paymentForBill(currentBill!.id, payments);
    final latestPayment = payments.isEmpty ? null : payments.first;
    final paymentCards = <_TenantDashboardPaymentCard>[];
    if (securityDepositError == null &&
        _hasOutstandingSecurityDeposit(securityDeposit)) {
      paymentCards.add(
        _TenantDashboardPaymentCard(
          priority: _securityDepositUrgency(
            securityDeposit!,
            latestSecurityDepositAttempt,
          ),
          child: _TenantSecurityDepositDashboardCard(
            deposit: securityDeposit!,
            latestAttempt: latestSecurityDepositAttempt,
            attemptsError: securityDepositAttemptsError,
            contactPhone: landlordContactPhone,
            contactError: landlordContactError,
            onRetryAttempts: onRetrySecurityDeposit ?? onRetryBills,
            onRetryContact: onRetryLandlordContact,
            onContactLandlord: onContactLandlord,
            onReuploadProof:
                onReuploadSecurityDepositProof ?? onOpenSecurityDeposit,
            onPayAgain: onPaySecurityDeposit ?? (_) => onOpenSecurityDeposit(),
          ),
        ),
      );
    }
    if (currentBill != null && billsError == null) {
      paymentCards.add(
        _TenantDashboardPaymentCard(
          priority: _tenantBillUrgency(currentBill!, billPayment),
          child: _TenantCurrentBillCard(
            bill: currentBill!,
            payment: billPayment,
            contactPhone: landlordContactPhone,
            contactError: landlordContactError,
            onRetryContact: onRetryLandlordContact,
            onContactLandlord: onContactLandlord,
            onOpenBill: () => onOpenBill(currentBill!),
            onReuploadProof: () =>
                (onReuploadRentProof ?? onOpenBill)(currentBill!),
            onPayAgain: () => onOpenBill(currentBill!),
          ),
        ),
      );
    }
    paymentCards.sort((left, right) => left.priority.compareTo(right.priority));

    return RefreshIndicator(
      color: OfferentlyDashboardColors.secondary,
      backgroundColor: OfferentlyDashboardColors.surface,
      onRefresh: onRefresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 448),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 112),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: Text(
                            'Hi $tenantName 👋',
                            style: offerentlyDashboardTextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w700,
                              color: OfferentlyDashboardColors.primary,
                              letterSpacing: -0.5,
                            ),
                          ),
                        ),
                        const _TenantActiveLeasePill(),
                      ],
                    ),
                    const SizedBox(height: 8),
                    _TenantPropertyCard(
                      propertyName: propertyName,
                      address: propertyAddress,
                      roomNumber: roomNumber,
                      joiningDate: joiningDate,
                      rentDueDay: rentDueDay,
                      onOpenSecurityDeposit: onOpenSecurityDeposit,
                    ),
                    if (securityDepositError != null) ...[
                      const SizedBox(height: 12),
                      _TenantDashboardError(
                        message:
                            'Unable to load your security deposit: '
                            '$securityDepositError',
                        onRetry: onRetrySecurityDeposit ?? onRetryBills,
                      ),
                    ],
                    for (
                      var index = 0;
                      index < paymentCards.length;
                      index++
                    ) ...[
                      const SizedBox(height: 12),
                      paymentCards[index].child,
                    ],
                    if (billsError != null)
                      _TenantDashboardError(
                        message: 'Unable to load rent bills: $billsError',
                        onRetry: onRetryBills,
                      )
                    else if (currentBill == null)
                      const _TenantDashboardEmptyState(
                        title: 'No rent bills yet',
                        message: 'A rent bill will appear here after your landlord issues it.',
                        icon: Icons.receipt_long_outlined,
                      )
                    else ...[
                      const SizedBox(height: 16),
                      _TenantBillBreakdownCard(bill: currentBill!),
                      if (_isTenantBillPayable(currentBill!, billPayment)) ...[
                        const SizedBox(height: 16),
                        _TenantOfflinePaymentCard(
                          onOpenBill: () => onOpenBill(currentBill!),
                        ),
                      ],
                    ],
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Recent Payment',
                            style: offerentlyDashboardTextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: OfferentlyDashboardColors.primary,
                            ),
                          ),
                        ),
                        _TenantTextAction(
                          label: 'View history',
                          onPressed: onOpenPaymentHistory,
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (paymentsError != null)
                      _TenantDashboardError(
                        message:
                            'Unable to load payment activity: $paymentsError',
                        onRetry: onRetryPayments,
                      )
                    else if (latestPayment == null)
                      const _TenantDashboardEmptyState(
                        title: 'No payment activity yet',
                        message: 'Your rent payment attempts will appear here.',
                        icon: Icons.payments_outlined,
                      )
                    else
                      _TenantLatestPaymentCard(
                        payment: latestPayment,
                        onOpenPaymentHistory: onOpenPaymentHistory,
                      ),
                    const SizedBox(height: 20),
                    TenantPreviousLeaseHistorySection(
                      tenantId: tenantId,
                      leasesStream: leasesStream,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TenantDashboardPaymentCard {
  const _TenantDashboardPaymentCard({
    required this.priority,
    required this.child,
  });

  final int priority;
  final Widget child;
}

class _TenantActiveLeasePill extends StatelessWidget {
  const _TenantActiveLeasePill();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: OfferentlyDashboardColors.successBackground,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: const BoxDecoration(
              color: OfferentlyDashboardColors.success,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            'Active Lease',
            style: offerentlyDashboardTextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: OfferentlyDashboardColors.successText,
              monospace: true,
            ),
          ),
        ],
      ),
    );
  }
}

class _TenantPropertyCard extends StatelessWidget {
  const _TenantPropertyCard({
    required this.propertyName,
    required this.address,
    required this.roomNumber,
    required this.rentDueDay,
    required this.joiningDate,
    required this.onOpenSecurityDeposit,
  });

  final String propertyName;
  final String address;
  final String roomNumber;
  final String? joiningDate;
  final int? rentDueDay;
  final VoidCallback onOpenSecurityDeposit;

  @override
  Widget build(BuildContext context) {
    final locality = _propertyLocality(address);
    return OfferentlyDashboardCard(
      padding: const EdgeInsets.all(10),
      color: OfferentlyDashboardColors.surfaceLow,
      borderRadius: 13,
      borderColor: const Color(0x140C4A42),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: OfferentlyDashboardColors.surfaceContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            alignment: Alignment.center,
            child: const Icon(
              Icons.apartment,
              size: 20,
              color: OfferentlyDashboardColors.primary,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        propertyName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: offerentlyDashboardTextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: OfferentlyDashboardColors.primary,
                        ),
                      ),
                    ),
                    if (locality.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Text(
                        locality,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: offerentlyDashboardTextStyle(
                          fontSize: 12,
                          color: OfferentlyDashboardColors.muted,
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  'Room $roomNumber'
                  '${address.isEmpty ? '' : ' · $address'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: offerentlyDashboardTextStyle(
                    fontSize: 12,
                    color: OfferentlyDashboardColors.muted,
                  ),
                ),
                if (joiningDate != null || rentDueDay != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    '${joiningDate == null ? '' : 'Joined ${formatLeaseJoiningDate(joiningDate!)}'}'
                    '${joiningDate != null && rentDueDay != null ? ' · ' : ''}'
                    '${rentDueDay == null ? '' : 'Monthly due day: ${formatRentDueDay(rentDueDay!)}'}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: offerentlyDashboardTextStyle(
                      fontSize: 11,
                      color: OfferentlyDashboardColors.muted,
                    ),
                  ),
                ],
              ],
            ),
          ),
          IconButton(
            key: const Key('open-security-deposit'),
            tooltip: 'Security deposit',
            onPressed: onOpenSecurityDeposit,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 32, height: 32),
            visualDensity: VisualDensity.compact,
            icon: const Icon(
              Icons.lock_outline,
              size: 19,
              color: OfferentlyDashboardColors.secondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _TenantSecurityDepositDashboardCard extends StatelessWidget {
  const _TenantSecurityDepositDashboardCard({
    required this.deposit,
    required this.latestAttempt,
    required this.attemptsError,
    required this.contactPhone,
    required this.contactError,
    required this.onRetryAttempts,
    required this.onRetryContact,
    required this.onContactLandlord,
    required this.onReuploadProof,
    required this.onPayAgain,
  });

  final SecurityDepositSummary deposit;
  final SecurityDepositAttempt? latestAttempt;
  final String? attemptsError;
  final String contactPhone;
  final String? contactError;
  final VoidCallback onRetryAttempts;
  final VoidCallback? onRetryContact;
  final VoidCallback? onContactLandlord;
  final VoidCallback onReuploadProof;
  final ValueChanged<int> onPayAgain;

  @override
  Widget build(BuildContext context) {
    final isRejected = latestAttempt?.status == 'rejected';
    final isPending =
        deposit.status == 'pending_verification' ||
        deposit.pendingAttemptId != null;
    final isSettled =
        deposit.outstandingPaise <= 0 || deposit.status == 'received';
    final statusLabel = isRejected
        ? 'Payment rejected'
        : isPending
        ? 'Pending confirmation'
        : isSettled
        ? 'Settled'
        : 'Payment due';
    final statusBackground = isRejected
        ? OfferentlyDashboardColors.errorBackground
        : isPending
        ? OfferentlyDashboardColors.warningBackground
        : isSettled
        ? OfferentlyDashboardColors.successBackground
        : OfferentlyDashboardColors.surface;
    final statusForeground = isRejected
        ? OfferentlyDashboardColors.errorText
        : isSettled
        ? OfferentlyDashboardColors.successText
        : OfferentlyDashboardColors.warningText;
    return Container(
      key: const Key('tenant-dashboard-security-deposit-card'),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: OfferentlyDashboardColors.primaryContainer,
        borderRadius: BorderRadius.circular(20),
        border: isRejected
            ? const Border(
                left: BorderSide(
                  color: OfferentlyDashboardColors.error,
                  width: 5,
                ),
              )
            : null,
        boxShadow: [
          BoxShadow(
            color: OfferentlyDashboardColors.primary.withValues(alpha: 0.14),
            blurRadius: 22,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'SECURITY DEPOSIT',
                  style: offerentlyDashboardTextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: const Color(0xFF81B9AE),
                    monospace: true,
                    letterSpacing: 1,
                  ),
                ),
              ),
              _TenantBillStatusPill(
                status: statusLabel,
                background: statusBackground,
                foreground: statusForeground,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            isRejected
                ? 'Your previous deposit proof was rejected'
                : isPending
                ? 'Awaiting landlord verification'
                : 'Amount remaining',
            style: offerentlyDashboardTextStyle(
              fontSize: 13,
              color: const Color(0xFFB5EEE2),
            ),
          ),
          const SizedBox(height: 3),
          Text(
            formatIndianRupeesFromPaise(deposit.outstandingPaise),
            key: const Key('tenant-dashboard-security-deposit-outstanding'),
            style: offerentlyDashboardTextStyle(
              fontSize: 30,
              fontWeight: FontWeight.w700,
              color: const Color(0xFF86F2E4),
              monospace: true,
              letterSpacing: -0.5,
            ),
          ),
          if (deposit.amountVerifiedPaise > 0) ...[
            const SizedBox(height: 5),
            Text(
              'Verified ${formatIndianRupeesFromPaise(deposit.amountVerifiedPaise)} '
              'of ${formatIndianRupeesFromPaise(deposit.amountRequiredPaise)}',
              style: offerentlyDashboardTextStyle(
                fontSize: 12,
                color: const Color(0xFFB5EEE2),
              ),
            ),
          ],
          if (isRejected) ...[
            const SizedBox(height: 10),
            _TenantRejectionReason(
              reason: latestAttempt?.rejectionReason,
              key: const Key('tenant-dashboard-deposit-rejection-reason'),
            ),
          ],
          if (!isSettled && attemptsError == null) ...[
            const SizedBox(height: 12),
            _TenantPaymentStatusFlow(
              statusIndex: _securityDepositStatusIndex(deposit, latestAttempt),
            ),
          ],
          if (isPending) ...[
            const SizedBox(height: 12),
            Text(
              'You can submit another installment after this payment is reviewed.',
              style: offerentlyDashboardTextStyle(
                fontSize: 12,
                color: OfferentlyDashboardColors.surface,
              ),
            ),
          ] else if (attemptsError != null) ...[
            const SizedBox(height: 12),
            _TenantDashboardError(
              message:
                  'Could not check your latest deposit proof. Please refresh '
                  'before paying again.',
              onRetry: onRetryAttempts,
            ),
          ] else if (isRejected) ...[
            const SizedBox(height: 12),
            Text(
              "Already paid? Don't pay again, just upload correct proof.",
              key: const Key('tenant-dashboard-deposit-rejected-warning'),
              style: offerentlyDashboardTextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: const Color(0xFFFFD6CE),
              ),
            ),
            const SizedBox(height: 8),
            _TenantPrimaryAction(
              key: const Key('tenant-dashboard-reupload-deposit-proof'),
              surfaceKey: const Key(
                'tenant-dashboard-reupload-deposit-proof-surface',
              ),
              label: 'Re-upload proof',
              onPressed: onReuploadProof,
            ),
            Align(
              alignment: Alignment.center,
              child: TextButton(
                key: const Key('tenant-dashboard-pay-deposit-again'),
                onPressed: () => onPayAgain(deposit.outstandingPaise),
                style: TextButton.styleFrom(
                  foregroundColor: OfferentlyDashboardColors.surface,
                  minimumSize: const Size(44, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('Pay again'),
              ),
            ),
            const Center(
              child: Text(
                'Only if your previous payment really failed.',
                style: TextStyle(color: Color(0xFFB5EEE2), fontSize: 11),
              ),
            ),
            _TenantLandlordContactAction(
              phone: contactPhone,
              error: contactError,
              onRetry: onRetryContact,
              onContact: onContactLandlord,
            ),
          ] else ...[
            const SizedBox(height: 14),
            _TenantPrimaryAction(
              key: const Key('tenant-dashboard-pay-security-deposit'),
              surfaceKey: const Key(
                'tenant-dashboard-pay-security-deposit-surface',
              ),
              label:
                  'Pay Deposit '
                  '(${formatIndianRupeesFromPaise(deposit.outstandingPaise)})',
              onPressed: () => onPayAgain(deposit.outstandingPaise),
            ),
            const SizedBox(height: 6),
            Text(
              'Submit payment using the property UPI details.',
              textAlign: TextAlign.center,
              style: offerentlyDashboardTextStyle(
                fontSize: 11,
                color: const Color(0xFFB5EEE2),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _TenantPaymentStatusFlow extends StatelessWidget {
  const _TenantPaymentStatusFlow({required this.statusIndex});

  final int statusIndex;

  @override
  Widget build(BuildContext context) {
    const labels = ['Due', 'Pending confirmation', 'Rejected', 'Settled'];
    return OfferentlyDashboardCard(
      padding: const EdgeInsets.all(6),
      color: OfferentlyDashboardColors.surfaceLow,
      borderRadius: 13,
      child: Row(
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              'STATUS FLOW:',
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 10,
                fontWeight: FontWeight.w500,
                color: OfferentlyDashboardColors.outline,
              ),
            ),
          ),
          for (var index = 0; index < labels.length; index++)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 1),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 44),
                  decoration: BoxDecoration(
                    color: index == statusIndex
                        ? OfferentlyDashboardColors.surface
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                    boxShadow: index == statusIndex
                        ? const [
                            BoxShadow(
                              color: Color(0x0A00322C),
                              blurRadius: 4,
                              offset: Offset(0, 1),
                            ),
                          ]
                        : null,
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    '${index + 1}. ${labels[index]}',
                    textAlign: TextAlign.center,
                    style: offerentlyDashboardTextStyle(
                      fontSize: 10,
                      color: index == statusIndex
                          ? OfferentlyDashboardColors.primary
                          : OfferentlyDashboardColors.muted,
                      fontWeight: index == statusIndex
                          ? FontWeight.w600
                          : FontWeight.w400,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _TenantRejectionReason extends StatelessWidget {
  const _TenantRejectionReason({required this.reason, super.key});

  final String? reason;

  @override
  Widget build(BuildContext context) {
    final message = reason?.trim();
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: OfferentlyDashboardColors.errorBackground,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        'Landlord feedback: ${message?.isNotEmpty == true ? message : 'Please upload a clearer screenshot or correct UTR.'}',
        style: offerentlyDashboardTextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          color: OfferentlyDashboardColors.errorText,
        ),
      ),
    );
  }
}

class _TenantLandlordContactAction extends StatelessWidget {
  const _TenantLandlordContactAction({
    required this.phone,
    required this.error,
    required this.onRetry,
    required this.onContact,
  });

  final String phone;
  final String? error;
  final VoidCallback? onRetry;
  final VoidCallback? onContact;

  @override
  Widget build(BuildContext context) {
    if (error != null) {
      return Row(
        children: [
          const Expanded(
            child: Text(
              'Landlord contact details are unavailable.',
              style: TextStyle(color: Color(0xFFB5EEE2), fontSize: 11),
            ),
          ),
          TextButton(onPressed: onRetry, child: const Text('Refresh')),
        ],
      );
    }
    if (phone.isEmpty || onContact == null) {
      return const Padding(
        padding: EdgeInsets.only(top: 6),
        child: Text(
          'Your landlord has not shared a contact number yet.',
          textAlign: TextAlign.center,
          style: TextStyle(color: Color(0xFFB5EEE2), fontSize: 11),
        ),
      );
    }
    return Align(
      alignment: Alignment.center,
      child: TextButton.icon(
        key: const Key('tenant-dashboard-contact-landlord'),
        onPressed: onContact,
        style: TextButton.styleFrom(
          foregroundColor: OfferentlyDashboardColors.surface,
          minimumSize: const Size(44, 36),
        ),
        icon: const Icon(Icons.chat_outlined, size: 17),
        label: const Text('Contact landlord'),
      ),
    );
  }
}

class _TenantCurrentBillCard extends StatelessWidget {
  const _TenantCurrentBillCard({
    required this.bill,
    required this.payment,
    required this.contactPhone,
    required this.contactError,
    required this.onRetryContact,
    required this.onContactLandlord,
    required this.onOpenBill,
    required this.onReuploadProof,
    required this.onPayAgain,
  });

  final TenantRentBill bill;
  final TenantPaymentHistoryEntry? payment;
  final String contactPhone;
  final String? contactError;
  final VoidCallback? onRetryContact;
  final VoidCallback? onContactLandlord;
  final VoidCallback onOpenBill;
  final VoidCallback onReuploadProof;
  final VoidCallback onPayAgain;

  @override
  Widget build(BuildContext context) {
    final isPayable = _isTenantBillPayable(bill, payment);
    final label = _tenantBillStatusLabel(bill, payment);
    final isSettled = label == 'Settled';
    final isRejected = payment?.status == 'rejected';
    final isPastDue = label == 'Past due' || label == 'Overdue';
    final needsAttention = isRejected || isPastDue;
    final statusColor = isSettled
        ? OfferentlyDashboardColors.successBackground
        : needsAttention
        ? OfferentlyDashboardColors.errorBackground
        : OfferentlyDashboardColors.warningBackground;
    final statusTextColor = isSettled
        ? OfferentlyDashboardColors.successText
        : needsAttention
        ? OfferentlyDashboardColors.errorText
        : OfferentlyDashboardColors.warningText;
    return Container(
      key: const Key('tenant-dashboard-hero-card'),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: OfferentlyDashboardColors.primaryContainer,
        borderRadius: BorderRadius.circular(20),
        border: needsAttention
            ? const Border(
                left: BorderSide(
                  color: OfferentlyDashboardColors.error,
                  width: 5,
                ),
              )
            : null,
        boxShadow: [
          BoxShadow(
            color: OfferentlyDashboardColors.primary.withValues(alpha: 0.18),
            blurRadius: 28,
            offset: const Offset(0, 12),
          ),
        ],
      ),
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
                      'CURRENT BILLING CYCLE',
                      style: offerentlyDashboardTextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: const Color(0xFF81B9AE),
                        monospace: true,
                        letterSpacing: 1,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      formatBillingMonth(bill.billingMonth),
                      style: offerentlyDashboardTextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        color: OfferentlyDashboardColors.surface,
                      ),
                    ),
                  ],
                ),
              ),
              _TenantBillStatusPill(
                status: _tenantBillStatusTitle(bill, payment),
                background: statusColor,
                foreground: statusTextColor,
              ),
            ],
          ),
          const SizedBox(height: 18),
          Text(
            bill.status == 'paid' ? 'TOTAL BILL' : 'TOTAL AMOUNT PAYABLE',
            style: offerentlyDashboardTextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: const Color(0xFF81B9AE),
            ),
          ),
          const SizedBox(height: 3),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                '₹',
                style: offerentlyDashboardTextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFF86F2E4),
                  monospace: true,
                ),
              ),
              const SizedBox(width: 5),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    formatIndianRupeesFromPaise(bill.total)
                        .replaceFirst('₹', ''),
                    key: const Key('tenant-dashboard-current-bill-total'),
                    style: offerentlyDashboardTextStyle(
                      fontSize: 36,
                      fontWeight: FontWeight.w700,
                      color: OfferentlyDashboardColors.surface,
                      monospace: true,
                      letterSpacing: -0.8,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              const Icon(
                Icons.event_outlined,
                size: 16,
                color: Color(0xFF81B9AE),
              ),
              const SizedBox(width: 6),
              Text(
                'Due by ${formatBillDate(bill.dueDate)}',
                style: offerentlyDashboardTextStyle(
                  fontSize: 13,
                  color: const Color(0xFFB5EEE2),
                ),
              ),
            ],
          ),
          if (!isSettled) ...[
            const SizedBox(height: 12),
            _TenantPaymentStatusFlow(
              statusIndex: _tenantPaymentStatusIndex(bill, payment),
            ),
          ],
          if (isRejected) ...[
            const SizedBox(height: 10),
            _TenantRejectionReason(
              reason: payment?.rejectionExplanation ?? payment?.rejectionReason,
              key: const Key('tenant-dashboard-rent-rejection-reason'),
            ),
          ],
          const SizedBox(height: 18),
          if (isPayable) ...[
            if (isRejected) ...[
              Text(
                "Already paid? Don't pay again, just upload correct proof.",
                key: const Key('tenant-dashboard-rent-rejected-warning'),
                style: offerentlyDashboardTextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: const Color(0xFFFFD6CE),
                ),
              ),
              const SizedBox(height: 8),
              _TenantPrimaryAction(
                key: const Key('tenant-dashboard-reupload-rent-proof'),
                surfaceKey: const Key(
                  'tenant-dashboard-reupload-rent-proof-surface',
                ),
                label: 'Re-upload proof',
                onPressed: onReuploadProof,
              ),
              Align(
                alignment: Alignment.center,
                child: TextButton(
                  key: const Key('tenant-dashboard-pay-rent-again'),
                  onPressed: onPayAgain,
                  style: TextButton.styleFrom(
                    foregroundColor: OfferentlyDashboardColors.surface,
                    minimumSize: const Size(44, 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text('Pay again'),
                ),
              ),
              const Center(
                child: Text(
                  'Only if your previous payment really failed.',
                  style: TextStyle(color: Color(0xFFB5EEE2), fontSize: 11),
                ),
              ),
              _TenantLandlordContactAction(
                phone: contactPhone,
                error: contactError,
                onRetry: onRetryContact,
                onContact: onContactLandlord,
              ),
            ] else ...[
              _TenantPrimaryAction(
                key: const Key('tenant-dashboard-pay-rent'),
                surfaceKey: const Key('tenant-dashboard-pay-rent-surface'),
                label: 'Pay Rent (${formatIndianRupeesFromPaise(bill.total)})',
                onPressed: onOpenBill,
              ),
              const SizedBox(height: 8),
              Center(
                child: TextButton(
                  key: const Key('tenant-dashboard-submit-upi-proof'),
                  onPressed: onOpenBill,
                  style: TextButton.styleFrom(
                    foregroundColor: OfferentlyDashboardColors.surface,
                    minimumSize: const Size(44, 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    textStyle: offerentlyDashboardTextStyle(
                      fontSize: 12,
                      color: OfferentlyDashboardColors.surface,
                    ),
                  ),
                  child: const Text(
                    'Already paid? Upload proof',
                    textAlign: TextAlign.center,
                    style: TextStyle(decoration: TextDecoration.underline),
                  ),
                ),
              ),
            ],
          ] else
            Text(
              bill.status == 'paid' || payment?.status == 'verified'
                  ? 'This bill is settled.'
                  : bill.status == 'payment_pending' ||
                        payment?.status == 'pending_verification'
                  ? 'Payment submitted and pending landlord confirmation.'
                  : 'Payment is unavailable for this bill right now.',
              style: offerentlyDashboardTextStyle(
                fontSize: 13,
                color: OfferentlyDashboardColors.surface,
              ),
            ),
        ],
      ),
    );
  }
}

class _TenantBillStatusPill extends StatelessWidget {
  const _TenantBillStatusPill({
    required this.status,
    required this.background,
    required this.foreground,
  });

  final String status;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 28, maxWidth: 190),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(30),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: foreground,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              status,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: offerentlyDashboardTextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: foreground,
                monospace: true,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TenantBillBreakdownCard extends StatelessWidget {
  const _TenantBillBreakdownCard({required this.bill});

  final TenantRentBill bill;

  @override
  Widget build(BuildContext context) {
    return OfferentlyDashboardCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                Icons.receipt_long,
                size: 20,
                color: OfferentlyDashboardColors.secondary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Itemized Rent Breakdown',
                  style: offerentlyDashboardTextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: OfferentlyDashboardColors.primary,
                  ),
                ),
              ),
              Text(
                bill.billingMonth.replaceAll('-', ' ').toUpperCase(),
                style: offerentlyDashboardTextStyle(
                  fontSize: 10,
                  color: OfferentlyDashboardColors.muted,
                  monospace: true,
                ),
              ),
            ],
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Divider(height: 1, color: Color(0x1ABFC8C5)),
          ),
          for (final item in bill.lineItems)
            _TenantBillRow(label: item.label, amountPaise: item.amount),
          if (bill.lateFineTotal != 0)
            _TenantBillRow(label: 'Late fine', amountPaise: bill.lateFineTotal),
          if (bill.adjustmentTotal != 0)
            _TenantBillRow(
              label: bill.adjustmentTotal < 0
                  ? 'Adjustment credit'
                  : 'Adjustment',
              amountPaise: bill.adjustmentTotal,
            ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Divider(height: 1, color: Color(0x1ABFC8C5)),
          ),
          _TenantBillRow(
            label: 'Total payable',
            amountPaise: bill.total,
            isEmphasized: true,
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: OfferentlyDashboardColors.surfaceLow,
              borderRadius: BorderRadius.circular(9),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.info_outline,
                  size: 17,
                  color: OfferentlyDashboardColors.outline,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Your itemized charges are provided by your landlord.',
                    style: offerentlyDashboardTextStyle(
                      fontSize: 11,
                      color: OfferentlyDashboardColors.muted,
                      height: 1.45,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TenantBillRow extends StatelessWidget {
  const _TenantBillRow({
    required this.label,
    required this.amountPaise,
    this.isEmphasized = false,
  });

  final String label;
  final int amountPaise;
  final bool isEmphasized;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: offerentlyDashboardTextStyle(
                fontSize: isEmphasized ? 16 : 14,
                fontWeight: isEmphasized ? FontWeight.w700 : FontWeight.w400,
                color: isEmphasized
                    ? OfferentlyDashboardColors.primary
                    : OfferentlyDashboardColors.muted,
              ),
            ),
          ),
          Text(
            formatIndianRupeesFromPaise(amountPaise),
            style: offerentlyDashboardTextStyle(
              fontSize: isEmphasized ? 20 : 14,
              fontWeight: isEmphasized ? FontWeight.w700 : FontWeight.w500,
              color: isEmphasized
                  ? OfferentlyDashboardColors.primary
                  : OfferentlyDashboardColors.text,
              monospace: true,
            ),
          ),
        ],
      ),
    );
  }
}

class _TenantLatestPaymentCard extends StatelessWidget {
  const _TenantLatestPaymentCard({
    required this.payment,
    required this.onOpenPaymentHistory,
  });

  final TenantPaymentHistoryEntry payment;
  final VoidCallback onOpenPaymentHistory;

  @override
  Widget build(BuildContext context) {
    final status = switch (payment.status) {
      'verified' => 'Settled',
      'pending_verification' => 'Pending confirmation',
      'rejected' => 'Rejected',
      _ => payment.status,
    };
    final isSettled = payment.status == 'verified';
    final foreground = isSettled
        ? OfferentlyDashboardColors.success
        : payment.status == 'rejected'
        ? OfferentlyDashboardColors.error
        : OfferentlyDashboardColors.warning;
    return OfferentlyDashboardCard(
      padding: const EdgeInsets.all(14),
      color: OfferentlyDashboardColors.surfaceLow,
      onTap: onOpenPaymentHistory,
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: isSettled
                  ? OfferentlyDashboardColors.successBackground
                  : OfferentlyDashboardColors.surface,
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Icon(
              isSettled ? Icons.verified_outlined : Icons.payments_outlined,
              size: 19,
              color: foreground,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${formatBillingMonth(payment.billingMonth)} Rent · '
                  '${formatIndianRupeesFromPaise(payment.amountPaise)}',
                  style: offerentlyDashboardTextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: OfferentlyDashboardColors.text,
                  ),
                ),
                Text(
                  '$status · '
                  '${payment.status == 'verified' ? 'Paid' : 'Submitted'} '
                  'on ${_formatTenantDate(payment.submittedAt)}',
                  style: offerentlyDashboardTextStyle(
                    fontSize: 12,
                    color: OfferentlyDashboardColors.muted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          _TenantTextAction(
            label: 'View Receipt',
            onPressed: onOpenPaymentHistory,
          ),
        ],
      ),
    );
  }
}

class _TenantOfflinePaymentCard extends StatelessWidget {
  const _TenantOfflinePaymentCard({required this.onOpenBill});

  final VoidCallback onOpenBill;

  @override
  Widget build(BuildContext context) {
    return OfferentlyDashboardCard(
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: const Color(0x4D86F2E4),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: const Icon(
              Icons.account_balance,
              size: 21,
              color: OfferentlyDashboardColors.secondary,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Already paid? Upload proof',
                  style: offerentlyDashboardTextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: OfferentlyDashboardColors.primary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'Submit your bank reference number to expedite reconciliation.',
                  style: offerentlyDashboardTextStyle(
                    fontSize: 12,
                    color: OfferentlyDashboardColors.muted,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 6),
                _TenantTextAction(
                  label: 'Upload proof',
                  trailingIcon: Icons.arrow_forward,
                  onPressed: onOpenBill,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TenantPrimaryAction extends StatelessWidget {
  const _TenantPrimaryAction({
    required this.label,
    required this.onPressed,
    this.surfaceKey,
    super.key,
  });

  final String label;
  final VoidCallback onPressed;
  final Key? surfaceKey;

  @override
  Widget build(BuildContext context) {
    return Material(
      key: surfaceKey,
      color: OfferentlyDashboardColors.surface,
      borderRadius: BorderRadius.circular(40),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(40),
        child: Container(
          constraints: const BoxConstraints(minHeight: 50),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          alignment: Alignment.center,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: offerentlyDashboardTextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: OfferentlyDashboardColors.primary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              const Icon(
                Icons.arrow_forward,
                size: 20,
                color: OfferentlyDashboardColors.primary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TenantTextAction extends StatelessWidget {
  const _TenantTextAction({
    required this.label,
    required this.onPressed,
    this.trailingIcon,
  });

  final String label;
  final VoidCallback onPressed;
  final IconData? trailingIcon;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: OfferentlyDashboardColors.secondary,
        minimumSize: const Size(36, 34),
        padding: const EdgeInsets.symmetric(horizontal: 3),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: offerentlyDashboardTextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: OfferentlyDashboardColors.secondary,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                decoration: trailingIcon == null
                    ? TextDecoration.underline
                    : TextDecoration.none,
              ),
            ),
          ),
          if (trailingIcon != null) ...[
            const SizedBox(width: 3),
            Icon(trailingIcon, size: 16),
          ],
        ],
      ),
    );
  }
}

class _TenantDashboardEmptyState extends StatelessWidget {
  const _TenantDashboardEmptyState({
    required this.title,
    required this.message,
    required this.icon,
  });

  final String title;
  final String message;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return OfferentlyDashboardCard(
      child: Row(
        children: [
          Icon(icon, size: 24, color: OfferentlyDashboardColors.outline),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: offerentlyDashboardTextStyle(
                    fontWeight: FontWeight.w600,
                    color: OfferentlyDashboardColors.primary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  message,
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
    );
  }
}

class _TenantDashboardError extends StatelessWidget {
  const _TenantDashboardError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return OfferentlyDashboardCard(
      color: OfferentlyDashboardColors.errorBackground,
      borderColor: OfferentlyDashboardColors.errorBorder,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            message,
            style: offerentlyDashboardTextStyle(
              fontSize: 12,
              color: OfferentlyDashboardColors.errorText,
            ),
          ),
          _TenantTextAction(label: 'Try again', onPressed: onRetry),
        ],
      ),
    );
  }
}

bool _hasOutstandingSecurityDeposit(SecurityDepositSummary? deposit) =>
    deposit != null &&
    deposit.outstandingPaise > 0 &&
    deposit.status != 'not_required' &&
    deposit.status != 'received';

TenantPaymentHistoryEntry? _paymentForBill(
  String billId,
  List<TenantPaymentHistoryEntry> payments,
) {
  for (final payment in payments) {
    if (payment.rentChargeId == billId) return payment;
  }
  return null;
}

bool _isTenantBillPayable(
  TenantRentBill bill,
  TenantPaymentHistoryEntry? payment,
) {
  return const {'finalized', 'due', 'overdue'}.contains(bill.status) &&
      payment?.status != 'pending_verification' &&
      payment?.status != 'verified';
}

String _tenantBillStatusTitle(
  TenantRentBill bill,
  TenantPaymentHistoryEntry? payment,
) {
  final label = _tenantBillStatusLabel(bill, payment);
  if (label == 'Settled') return 'Settled';
  if (label == 'Pending confirmation') return 'Pending confirmation';
  if (label == 'Payment rejected') return 'Payment rejected';
  return label == 'Due' ? 'Payment Due' : 'Payment Due • $label';
}

String _propertyLocality(String address) {
  final parts = address
      .split(',')
      .map((part) => part.trim())
      .where((part) => part.isNotEmpty)
      .toList();
  if (parts.length > 1) return parts[1];
  return parts.isEmpty ? '' : parts.first;
}

int _tenantPaymentStatusIndex(
  TenantRentBill bill,
  TenantPaymentHistoryEntry? payment,
) {
  if (bill.status == 'paid' || payment?.status == 'verified') return 3;
  if (payment?.status == 'rejected') return 2;
  if (bill.status == 'payment_pending' ||
      payment?.status == 'pending_verification') {
    return 1;
  }
  return 0;
}

int _securityDepositUrgency(
  SecurityDepositSummary deposit,
  SecurityDepositAttempt? latestAttempt,
) {
  if (latestAttempt?.status == 'rejected') return 0;
  if (deposit.status == 'pending_verification' ||
      deposit.pendingAttemptId != null) {
    return 3;
  }
  if (deposit.outstandingPaise > 0) return 2;
  return 4;
}

int _securityDepositStatusIndex(
  SecurityDepositSummary deposit,
  SecurityDepositAttempt? latestAttempt,
) {
  if (latestAttempt?.status == 'rejected') return 2;
  if (deposit.status == 'pending_verification' ||
      deposit.pendingAttemptId != null) {
    return 1;
  }
  if (deposit.outstandingPaise <= 0 || deposit.status == 'received') return 3;
  return 0;
}

int _tenantBillUrgency(
  TenantRentBill bill,
  TenantPaymentHistoryEntry? payment,
) {
  if (payment?.status == 'rejected') return 0;
  final status = _tenantBillStatusLabel(bill, payment);
  if (status == 'Overdue' || status == 'Past due') return 1;
  if (_isTenantBillPayable(bill, payment)) return 2;
  if (status == 'Pending confirmation') return 3;
  return 4;
}

String _tenantBillStatusLabel(
  TenantRentBill bill,
  TenantPaymentHistoryEntry? payment,
) {
  if (bill.status == 'paid' || payment?.status == 'verified') {
    return 'Settled';
  }
  if (payment?.status == 'rejected') return 'Payment rejected';
  if (bill.status == 'payment_pending' ||
      payment?.status == 'pending_verification') {
    return 'Pending confirmation';
  }
  if (bill.status == 'overdue') return 'Overdue';
  final dueDate = DateTime.tryParse(bill.dueDate);
  if (dueDate != null) {
    final today = DateTime.now();
    final todayDate = DateTime(today.year, today.month, today.day);
    final dueDateOnly = DateTime(dueDate.year, dueDate.month, dueDate.day);
    final daysUntilDue = dueDateOnly.difference(todayDate).inDays;
    if (daysUntilDue < 0) return 'Past due';
    if (daysUntilDue == 0) return 'Due today';
    return 'Due in $daysUntilDue days';
  }
  return 'Due';
}

TenantRentBill? _selectTenantBill(
  List<TenantRentBill> bills,
  String activePropertyId,
) {
  final matchingBills =
      bills
          .where(
            (bill) =>
                bill.propertyId == null || bill.propertyId == activePropertyId,
          )
          .toList()
        ..sort((left, right) {
          final monthOrder = right.billingMonth.compareTo(left.billingMonth);
          return monthOrder != 0 ? monthOrder : right.id.compareTo(left.id);
        });
  if (matchingBills.isEmpty) return null;

  for (final bill in matchingBills) {
    if (bill.status == 'payment_pending') return bill;
  }
  final overdueBills =
      matchingBills.where((bill) => bill.status == 'overdue').toList()
        ..sort((left, right) => left.dueDate.compareTo(right.dueDate));
  if (overdueBills.isNotEmpty) return overdueBills.first;

  final currentMonth = _currentTenantBillingMonth();
  for (final bill in matchingBills) {
    if (bill.billingMonth == currentMonth) return bill;
  }
  for (final bill in matchingBills) {
    if (bill.status != 'paid') return bill;
  }
  return matchingBills.first;
}

String _currentTenantBillingMonth() {
  final now = DateTime.now();
  return '${now.year.toString().padLeft(4, '0')}-'
      '${now.month.toString().padLeft(2, '0')}';
}

String _tenantName(Map<String, dynamic> userData) {
  final value = userData['fullName'];
  final authName = FirebaseAuth.instance.currentUser?.displayName;
  final name = value is String && value.trim().isNotEmpty
      ? value.trim()
      : authName?.trim();
  if (name == null || name.isEmpty) return 'there';
  return name.split(RegExp(r'\s+')).first;
}

String _formatTenantDate(DateTime date) {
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
  return '${months[date.month - 1]} ${date.day.toString().padLeft(2, '0')}';
}
