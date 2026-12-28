import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../models/property_address.dart';
import '../../services/monthly_billing_repository.dart';
import '../../services/property_service.dart';
import '../../services/property_payment_details.dart';
import '../../services/tenant_invite_links.dart';
import '../../widgets/property_qr_image_upload_field.dart';

import '../offerently_dashboard_design.dart';
import 'landlord_expense_management_screen.dart';

class PropertyDetailsScreen extends StatefulWidget {
  final String propertyId;
  final Map<String, dynamic> propertyData;
  final VoidCallback? onAssignTenant;

  const PropertyDetailsScreen({
    super.key,
    required this.propertyId,
    required this.propertyData,
    this.onAssignTenant,
  });

  @override
  State<PropertyDetailsScreen> createState() => _PropertyDetailsScreenState();
}

class _PropertyDetailsScreenState extends State<PropertyDetailsScreen> {
  final PropertyService _propertyService = PropertyService();
  late Map<String, dynamic> _propertyData;
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _unitsStream;
  late final String _billingMonth;
  late final Stream<List<BillingLease>> _leasesStream;
  late final Stream<Map<String, RentChargeRecord>> _chargesStream;
  String _unitFilter = 'All';

  @override
  void initState() {
    super.initState();
    _propertyData = Map<String, dynamic>.from(widget.propertyData);
    _unitsStream = _propertyService.getPropertyUnitsStream(widget.propertyId);
    final now = DateTime.now();
    _billingMonth = '${now.year}-${now.month.toString().padLeft(2, '0')}';
    _leasesStream = _propertyService.watchLandlordLeases();
    _chargesStream = _propertyService.watchChargesForMonth(_billingMonth);
  }

  Future<void> _copyInviteValue(String value, String label) async {
    try {
      await Clipboard.setData(ClipboardData(text: value));
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('$label copied.')));
    } on PlatformException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not copy the $label: ${error.message}')),
      );
    }
  }

  Future<void> _shareInviteOnWhatsApp({
    required String propertyName,
    required String joinCode,
  }) async {
    try {
      final launched = await launchUrl(
        tenantInviteWhatsAppUri(propertyName: propertyName, joinCode: joinCode),
        mode: LaunchMode.externalApplication,
      );
      if (!mounted || launched) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open WhatsApp to share.')),
      );
    } on PlatformException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open WhatsApp: ${error.message}')),
      );
    }
  }

  void _showEditUpiConfigurationDialog() {
    final formKey = GlobalKey<FormState>();
    final upiIdCtrl = TextEditingController(
      text: _propertyData['upiId'] as String? ?? '',
    );
    final displayNameCtrl = TextEditingController(
      text: _propertyData['upiDisplayName'] as String? ?? '',
    );
    bool isSaving = false;
    bool isQrUploading = false;
    String? qrImageUrl = _propertyData['upiQrImageUrl'] is String
        ? (_propertyData['upiQrImageUrl'] as String).trim()
        : null;
    String? errorText;

    showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Property UPI Details'),
          content: SingleChildScrollView(
            child: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: upiIdCtrl,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      labelText: 'UPI ID *',
                      hintText: 'name@bank',
                      border: OutlineInputBorder(),
                    ),
                    validator: validateUpiId,
                  ),
                  const SizedBox(height: 12),
                  PropertyQrImageUploadField(
                    imageUrl: qrImageUrl,
                    propertyId: widget.propertyId,
                    onChanged: (url) => setDialogState(() {
                      qrImageUrl = url;
                      errorText = null;
                    }),
                    onUploadingChanged: (uploading) =>
                        setDialogState(() => isQrUploading = uploading),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: displayNameCtrl,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      labelText: 'Recipient Display Name *',
                      border: OutlineInputBorder(),
                    ),
                    validator: validateUpiDisplayName,
                  ),
                  if (errorText != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      errorText!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: isSaving || isQrUploading
                  ? null
                  : () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: isSaving || isQrUploading
                  ? null
                  : () async {
                      if (!formKey.currentState!.validate()) return;
                      setDialogState(() {
                        isSaving = true;
                        errorText = null;
                      });
                      try {
                        await _propertyService.updatePropertyUpiDetails(
                          propertyId: widget.propertyId,
                          upiId: upiIdCtrl.text,
                          upiQrImageUrl: qrImageUrl,
                          upiDisplayName: displayNameCtrl.text,
                        );
                        if (!mounted || !dialogContext.mounted) return;
                        setState(() {
                          _propertyData
                            ..['upiId'] = upiIdCtrl.text.trim()
                            ..['upiDisplayName'] = displayNameCtrl.text.trim();
                          if (qrImageUrl == null) {
                            _propertyData.remove('upiQrImageUrl');
                          } else {
                            _propertyData['upiQrImageUrl'] = qrImageUrl;
                          }
                        });
                        Navigator.pop(dialogContext);
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Property UPI details saved.'),
                          ),
                        );
                      } catch (error) {
                        setDialogState(() {
                          isSaving = false;
                          errorText = 'Could not save UPI details: $error';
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

  // ───────────────────────── ADD UNIT SHEET ─────────────────────────

  void _showAddUnitSheet() {
    final scaffoldMessenger = ScaffoldMessenger.of(context);
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _AddUnitSheet(
        propertyId: widget.propertyId,
        propertyService: _propertyService,
        scaffoldMessenger: scaffoldMessenger,
      ),
    );
  }

  // ───────────────────────── OCCUPIED ROOM DIALOG (END LEASE & HISTORY) ─────────────────────────

  void _showOccupiedUnitDialog({
    required String unitId,
    required String roomNumber,
    required String leaseId,
  }) {
    showDialog(
      context: context,
      builder: (dialogCtx) {
        return FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          future: _propertyService.getLease(leaseId),
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const AlertDialog(
                content: SizedBox(
                  height: 80,
                  child: Center(child: CircularProgressIndicator()),
                ),
              );
            }

            final leaseData = snapshot.data?.data();
            if (leaseData == null) {
              return AlertDialog(
                title: Text('Room $roomNumber'),
                content: const Text('Lease details not found.'),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(dialogCtx),
                    child: const Text('Close'),
                  ),
                ],
              );
            }

            final tenantName = leaseData['tenantName'] ?? 'Tenant';
            final tenantPhone = leaseData['tenantPhone'] ?? '';
            final joiningDate = leaseData['joiningDate'] ?? 'N/A';
            final rentPaise = (leaseData['currentBaseRent'] ?? 0) as int;
            final rentRupees = (rentPaise / 100).toStringAsFixed(0);

            return AlertDialog(
              title: Row(
                children: [
                  const Icon(Icons.person, color: Colors.blue),
                  const SizedBox(width: 8),
                  Expanded(child: Text('Room $roomNumber Tenancy')),
                ],
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tenantName,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (tenantPhone.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      tenantPhone,
                      style: TextStyle(
                        color: Colors.grey.shade600,
                        fontSize: 13,
                      ),
                    ),
                  ],
                  const Divider(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Joining Date:',
                        style: TextStyle(color: Colors.black54),
                      ),
                      Text(
                        joiningDate,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Monthly Rent:',
                        style: TextStyle(color: Colors.black54),
                      ),
                      Text(
                        '₹$rentRupees',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          color: Colors.blue,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    Navigator.pop(dialogCtx);
                    _showRoomHistoryDialog(
                      unitId: unitId,
                      roomNumber: roomNumber,
                    );
                  },
                  child: const Text('Room History'),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
                  onPressed: () {
                    Navigator.pop(dialogCtx);
                    _showEndLeaseDialog(
                      leaseId: leaseId,
                      roomNumber: roomNumber,
                      tenantName: tenantName,
                      joiningDate: joiningDate,
                    );
                  },
                  child: const Text(
                    'End Lease / Move Out',
                    style: TextStyle(color: Colors.white),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  // ───────────────────────── END LEASE DIALOG ─────────────────────────

  void _showEndLeaseDialog({
    required String leaseId,
    required String roomNumber,
    required String tenantName,
    required String joiningDate,
  }) {
    DateTime endDate = DateTime.now();
    final reasonCtrl = TextEditingController();
    bool isSubmitting = false;

    showDialog(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final dateStr =
                '${endDate.year}-${endDate.month.toString().padLeft(2, '0')}-${endDate.day.toString().padLeft(2, '0')}';

            return AlertDialog(
              title: Text('End Lease for Room $roomNumber'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Ending tenancy for $tenantName. The room will become vacant, and historical records will be preserved.',
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'End / Move-out Date *',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Text(
                          dateStr,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const Spacer(),
                        TextButton(
                          onPressed: () async {
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: endDate,
                              firstDate: DateTime(2020),
                              lastDate: DateTime(2035),
                            );
                            if (picked != null) {
                              setDialogState(() => endDate = picked);
                            }
                          },
                          child: const Text('Change Date'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: reasonCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Reason for Leaving (Optional)',
                        hintText: 'e.g. Relocating, lease expired',
                        border: OutlineInputBorder(),
                      ),
                      maxLines: 2,
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogCtx),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
                  onPressed: isSubmitting
                      ? null
                      : () async {
                          setDialogState(() => isSubmitting = true);
                          try {
                            await _propertyService.endLease(
                              leaseId: leaseId,
                              endDate: dateStr,
                              endReason: reasonCtrl.text.trim(),
                            );
                            if (!mounted) return;
                            Navigator.pop(dialogCtx);
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Lease ended. Room is now vacant.',
                                ),
                              ),
                            );
                          } catch (e) {
                            setDialogState(() => isSubmitting = false);
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Error ending lease: $e')),
                            );
                          }
                        },
                  child: isSubmitting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text(
                          'Confirm End Lease',
                          style: TextStyle(color: Colors.white),
                        ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  // ───────────────────────── ROOM HISTORY DIALOG ─────────────────────────

  void _showRoomHistoryDialog({
    required String unitId,
    required String roomNumber,
  }) {
    showDialog(
      context: context,
      builder: (dialogCtx) {
        return AlertDialog(
          title: Text('Room $roomNumber Tenancy History'),
          content: SizedBox(
            width: double.maxFinite,
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: _propertyService.getUnitLeasesStream(unitId),
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const SizedBox(
                    height: 80,
                    child: Center(child: CircularProgressIndicator()),
                  );
                }

                final leases = snapshot.data?.docs ?? [];
                if (leases.isEmpty) {
                  return const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16.0),
                    child: Text(
                      'No historical tenancies recorded for this room.',
                    ),
                  );
                }

                return ListView.separated(
                  shrinkWrap: true,
                  itemCount: leases.length,
                  separatorBuilder: (_, __) => const Divider(),
                  itemBuilder: (context, index) {
                    final data = leases[index].data();
                    final tenant = data['tenantName'] ?? 'Tenant';
                    final joinDate = data['joiningDate'] ?? 'N/A';
                    final endDate = data['endDate'] ?? 'Present';
                    final status = data['status'] ?? 'ended';
                    final isActive = status == 'active';

                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: CircleAvatar(
                        backgroundColor: isActive
                            ? Colors.green.shade50
                            : Colors.grey.shade100,
                        child: Icon(
                          Icons.person,
                          color: isActive ? Colors.green : Colors.grey,
                        ),
                      ),
                      title: Text(
                        tenant,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      subtitle: Text('$joinDate → $endDate'),
                      trailing: Chip(
                        label: Text(
                          isActive ? 'Active' : 'Ended',
                          style: TextStyle(
                            fontSize: 11,
                            color: isActive
                                ? Colors.green.shade800
                                : Colors.grey.shade700,
                          ),
                        ),
                        backgroundColor: isActive
                            ? Colors.green.shade100
                            : Colors.grey.shade200,
                      ),
                    );
                  },
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogCtx),
              child: const Text('Close'),
            ),
          ],
        );
      },
    );
  }

  // ───────────────────────── BUILD VIEW ─────────────────────────

  @override
  Widget build(BuildContext context) {
    final name = _propertyData['name'] is String
        ? _propertyData['name'] as String
        : 'Property';
    final locality = _propertyData['locality'] is String
        ? (_propertyData['locality'] as String).trim()
        : '';
    final city = _propertyData['city'] is String
        ? (_propertyData['city'] as String).trim()
        : '';
    final address = [
      locality,
      city,
    ].where((part) => part.isNotEmpty).join(', ');
    final displayAddress = address.isEmpty
        ? displayPropertyAddress(_propertyData)
        : address;
    final type = _propertyData['propertyType'] is String
        ? (_propertyData['propertyType'] as String).trim()
        : 'Property';
    final photoUrls = _propertyData['photoUrls'];
    final photoUrl =
        photoUrls is List && photoUrls.isNotEmpty && photoUrls.first is String
        ? (photoUrls.first as String).trim()
        : '';
    final rawAmenities = _propertyData['amenities'];
    final amenities = rawAmenities is List
        ? rawAmenities.whereType<String>().toList(growable: false)
        : const <String>[];
    final joinCode = _propertyData['joinCode'] is String
        ? (_propertyData['joinCode'] as String).trim()
        : '';
    final qrImageUrl = _propertyData['upiQrImageUrl'] is String
        ? (_propertyData['upiQrImageUrl'] as String).trim()
        : '';

    return Scaffold(
      backgroundColor: OfferentlyDashboardColors.background,
      appBar: AppBar(
        backgroundColor: OfferentlyDashboardColors.background,
        foregroundColor: OfferentlyDashboardColors.primary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          key: const Key('property-details-back'),
          tooltip: 'Back to Properties',
          onPressed: () => Navigator.maybePop(context),
          icon: const Icon(Icons.arrow_back),
        ),
        centerTitle: true,
        title: Text(
          name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: offerentlyDashboardTextStyle(
            fontSize: 19,
            fontWeight: FontWeight.w700,
            color: OfferentlyDashboardColors.primary,
          ),
        ),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'More property options',
            icon: const Icon(Icons.more_vert),
            onSelected: (action) {
              switch (action) {
                case 'copy_join_code':
                  if (joinCode.isEmpty) return;
                  Clipboard.setData(ClipboardData(text: joinCode));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Tenant join code copied.')),
                  );
                  break;
                case 'upi':
                  _showEditUpiConfigurationDialog();
                  break;
                case 'expenses':
                  _openExpenses();
                  break;
              }
            },
            itemBuilder: (context) => [
              if (joinCode.isNotEmpty)
                const PopupMenuItem(
                  value: 'copy_join_code',
                  child: Text('Copy tenant join code'),
                ),
              const PopupMenuItem(
                value: 'upi',
                child: Text('Edit payment details'),
              ),
              const PopupMenuItem(
                value: 'expenses',
                child: Text('Property expenses'),
              ),
            ],
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _unitsStream,
        builder: (context, unitsSnapshot) {
          return StreamBuilder<List<BillingLease>>(
            stream: _leasesStream,
            builder: (context, leasesSnapshot) {
              return StreamBuilder<Map<String, RentChargeRecord>>(
                stream: _chargesStream,
                builder: (context, chargesSnapshot) {
                  final units = unitsSnapshot.data?.docs ?? const [];
                  final leases = (leasesSnapshot.data ?? const [])
                      .where(
                        (lease) =>
                            lease.propertyId == widget.propertyId &&
                            lease.status == 'active',
                      )
                      .toList(growable: false);
                  return _buildPropertyContent(
                    name: name,
                    location: displayAddress,
                    type: type.isEmpty ? 'Property' : type,
                    photoUrl: photoUrl,
                    amenities: amenities,
                    units: units,
                    unitsLoading:
                        unitsSnapshot.connectionState ==
                            ConnectionState.waiting &&
                        !unitsSnapshot.hasData &&
                        !unitsSnapshot.hasError,
                    unitsError: unitsSnapshot.error,
                    leases: leases,
                    leasesLoading:
                        leasesSnapshot.connectionState ==
                            ConnectionState.waiting &&
                        !leasesSnapshot.hasData &&
                        !leasesSnapshot.hasError,
                    leasesError: leasesSnapshot.error,
                    charges: chargesSnapshot.data ?? const {},
                    chargesLoading:
                        chargesSnapshot.connectionState ==
                        ConnectionState.waiting,
                    chargesError: chargesSnapshot.error,
                    qrImageUrl: qrImageUrl,
                    joinCode: joinCode,
                  );
                },
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildPropertyContent({
    required String name,
    required String location,
    required String type,
    required String photoUrl,
    required List<String> amenities,
    required List<QueryDocumentSnapshot<Map<String, dynamic>>> units,
    required bool unitsLoading,
    required Object? unitsError,
    required List<BillingLease> leases,
    required bool leasesLoading,
    required Object? leasesError,
    required Map<String, RentChargeRecord> charges,
    required bool chargesLoading,
    required Object? chargesError,
    required String qrImageUrl,
    required String joinCode,
  }) {
    final leaseByUnit = {for (final lease in leases) lease.unitId: lease};
    final occupiedCount = units
        .where((unit) => unit.data()['status'] == 'occupied')
        .length;
    final rentTotalPaise = leases.fold<int>(
      0,
      (total, lease) => total + lease.currentBaseRent,
    );
    final unitCountLabel = unitsLoading
        ? '…'
        : unitsError != null
        ? '—'
        : '${units.length}';
    final occupiedCountLabel = unitsLoading
        ? '…'
        : unitsError != null
        ? '—'
        : '$occupiedCount';
    final vacantCountLabel = unitsLoading
        ? '…'
        : unitsError != null
        ? '—'
        : '${units.length - occupiedCount}';
    final visibleUnits = units
        .where((unit) {
          final status = unit.data()['status'];
          return _unitFilter == 'All' ||
              (_unitFilter == 'Occupied' && status == 'occupied') ||
              (_unitFilter == 'Vacant' && status == 'vacant');
        })
        .toList(growable: false);

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            _PropertyHeroCard(
              name: name,
              location: location,
              propertyType: type,
              occupancyLabel: unitsLoading
                  ? 'Loading units'
                  : unitsError != null
                  ? 'Unavailable'
                  : units.isEmpty
                  ? 'No units'
                  : '$occupiedCount/${units.length} Occupied',
              photoUrl: photoUrl,
              amenities: amenities,
            ),
            if (isValidTenantJoinCode(joinCode)) ...[
              const SizedBox(height: 14),
              Card(
                key: const Key('property-tenant-invite'),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Invite a tenant',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Share this link with someone who has Rently installed, '
                        'or send the code in WhatsApp.',
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'JOIN CODE',
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                      const SizedBox(height: 4),
                      SelectableText(
                        joinCode,
                        key: const Key('property-tenant-join-code'),
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                          letterSpacing: 2,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'INVITE LINK',
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                      const SizedBox(height: 4),
                      SelectableText(
                        tenantInviteUri(joinCode).toString(),
                        key: const Key('property-tenant-invite-link'),
                      ),
                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            key: const Key('copy-property-invite-link'),
                            onPressed: () => _copyInviteValue(
                              tenantInviteUri(joinCode).toString(),
                              'Invite link',
                            ),
                            icon: const Icon(Icons.link),
                            label: const Text('Copy link'),
                          ),
                          FilledButton.icon(
                            key: const Key('share-property-invite-whatsapp'),
                            onPressed: () => _shareInviteOnWhatsApp(
                              propertyName: name,
                              joinCode: joinCode,
                            ),
                            icon: const Icon(Icons.chat_outlined),
                            label: const Text('WhatsApp'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
            if (unitsError != null) ...[
              const SizedBox(height: 10),
              _PropertyDetailNotice(
                message: 'Unable to load units: $unitsError',
              ),
            ],
            if (leasesError != null) ...[
              const SizedBox(height: 10),
              _PropertyDetailNotice(
                message: 'Unable to load current tenancies: $leasesError',
              ),
            ],
            if (chargesError != null) ...[
              const SizedBox(height: 10),
              _PropertyDetailNotice(
                message:
                    'Current month payment statuses are unavailable: $chargesError',
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: _PropertySummaryCard(
                    label: 'Total Units',
                    value: unitsLoading
                        ? '…'
                        : unitsError != null
                        ? '—'
                        : '${units.length}',
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _PropertySummaryCard(
                    label: 'Occupied',
                    value: unitsLoading
                        ? '…'
                        : unitsError != null
                        ? '—'
                        : '$occupiedCount / ${units.length}',
                    valueColor: OfferentlyDashboardColors.secondary,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _PropertySummaryCard(
                    label: 'Monthly Rent',
                    value: leasesLoading
                        ? '…'
                        : leasesError != null
                        ? '—'
                        : formatPaise(rentTotalPaise),
                    valueColor: OfferentlyDashboardColors.secondary,
                    compact: true,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 22),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Units ($unitCountLabel)',
                    style: offerentlyDashboardTextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.w700,
                      color: OfferentlyDashboardColors.primary,
                    ),
                  ),
                ),
                FilledButton.icon(
                  key: const Key('property-details-add-unit'),
                  onPressed: _showAddUnitSheet,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Add Unit'),
                  style: FilledButton.styleFrom(
                    backgroundColor: OfferentlyDashboardColors.primaryContainer,
                    foregroundColor: OfferentlyDashboardColors.surface,
                    shape: const StadiumBorder(),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final filter in const ['All', 'Occupied', 'Vacant'])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        key: Key('property-unit-filter-$filter'),
                        label: Text(switch (filter) {
                          'All' => 'All ($unitCountLabel)',
                          'Occupied' => 'Occupied ($occupiedCountLabel)',
                          _ => 'Vacant ($vacantCountLabel)',
                        }),
                        selected: _unitFilter == filter,
                        onSelected: (_) => setState(() => _unitFilter = filter),
                        selectedColor:
                            OfferentlyDashboardColors.primaryContainer,
                        labelStyle: TextStyle(
                          color: _unitFilter == filter
                              ? OfferentlyDashboardColors.surface
                              : OfferentlyDashboardColors.muted,
                          fontWeight: FontWeight.w600,
                        ),
                        side: BorderSide(
                          color: OfferentlyDashboardColors.outlineVariant
                              .withValues(alpha: 0.5),
                        ),
                        showCheckmark: false,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            if (unitsLoading)
              const OfferentlyDashboardCard(
                child: Center(
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              )
            else if (unitsError != null)
              const OfferentlyDashboardCard(
                child: Text(
                  'Unit information is temporarily unavailable.',
                  textAlign: TextAlign.center,
                ),
              )
            else if (units.isEmpty)
              _PropertyEmptyUnitsCard(onAddUnit: _showAddUnitSheet)
            else if (visibleUnits.isEmpty)
              OfferentlyDashboardCard(
                child: Text(
                  'No ${_unitFilter.toLowerCase()} units.',
                  textAlign: TextAlign.center,
                  style: offerentlyDashboardTextStyle(
                    color: OfferentlyDashboardColors.muted,
                  ),
                ),
              )
            else
              for (final unit in visibleUnits) ...[
                Builder(
                  builder: (context) {
                    final data = unit.data();
                    final currentLeaseId = data['currentLeaseId'] is String
                        ? data['currentLeaseId'] as String
                        : null;
                    final activeLease = leaseByUnit[unit.id];
                    final charge = activeLease == null
                        ? null
                        : charges[activeLease.id];
                    final roomNumber = data['roomNumber'] is String
                        ? data['roomNumber'] as String
                        : '';
                    final baseRent = data['baseRent'] is int
                        ? data['baseRent'] as int
                        : 0;
                    final rentPaise = activeLease?.currentBaseRent ?? baseRent;
                    final depositValue = data['securityDepositRequiredPaise'];
                    final depositPaise = depositValue is int
                        ? depositValue
                        : null;
                    final isOccupied = data['status'] == 'occupied';
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _PropertyUnitCard(
                        roomNumber: roomNumber,
                        tenantName: activeLease?.tenantName,
                        rent: formatPaise(rentPaise),
                        deposit: depositPaise == null
                            ? 'Deposit not set'
                            : depositPaise == 0
                            ? 'No deposit'
                            : 'Deposit ${formatPaise(depositPaise)}',
                        occupied: isOccupied,
                        paymentStatus: _paymentStatusFor(
                          charge: charge,
                          occupied: isOccupied,
                          loading: chargesLoading || leasesLoading,
                          hasError: chargesError != null || leasesError != null,
                        ),
                        onTap: () {
                          if (isOccupied && currentLeaseId != null) {
                            _showOccupiedUnitDialog(
                              unitId: unit.id,
                              roomNumber: roomNumber,
                              leaseId: currentLeaseId,
                            );
                          } else {
                            _showRoomHistoryDialog(
                              unitId: unit.id,
                              roomNumber: roomNumber,
                            );
                          }
                        },
                        onAssignTenant: widget.onAssignTenant,
                      ),
                    );
                  },
                ),
              ],
            const SizedBox(height: 14),
            OfferentlyDashboardCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(
                      Icons.qr_code_2,
                      color: OfferentlyDashboardColors.primary,
                    ),
                    title: const Text('Property UPI Payment Details'),
                    subtitle: Text(
                      (_propertyData['upiId'] as String?)?.isNotEmpty == true
                          ? '${_propertyData['upiDisplayName'] ?? ''} · ${_propertyData['upiId']}'
                          : 'Not configured',
                    ),
                    trailing: IconButton(
                      tooltip: 'Edit UPI details',
                      icon: const Icon(Icons.edit_outlined),
                      onPressed: _showEditUpiConfigurationDialog,
                    ),
                  ),
                  if (qrImageUrl.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      child: Image.network(
                        qrImageUrl,
                        key: const Key('property-details-saved-qr'),
                        width: 160,
                        height: 160,
                        fit: BoxFit.contain,
                        errorBuilder: (context, error, stackTrace) =>
                            const Text('Saved QR image could not be loaded.'),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            OfferentlyDashboardCard(
              padding: EdgeInsets.zero,
              child: Material(
                color: Colors.transparent,
                child: ListTile(
                  key: const Key('property-expenses-entry'),
                  leading: const Icon(
                    Icons.receipt_long_outlined,
                    color: OfferentlyDashboardColors.primary,
                  ),
                  title: const Text('Expenses'),
                  subtitle: const Text('View and manage property expenses'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _openExpenses,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _paymentStatusFor({
    required RentChargeRecord? charge,
    required bool occupied,
    required bool loading,
    required bool hasError,
  }) {
    if (!occupied) return 'Vacant';
    if (hasError) return 'Unavailable';
    if (loading) return 'Loading';
    if (charge == null) return 'Not billed';
    return switch (charge.status) {
      'paid' => 'Paid',
      'payment_pending' => 'In review',
      'due' => 'Due',
      'overdue' => 'Overdue',
      'finalized' => 'Billed',
      'draft' => 'Not finalized',
      _ => 'Unknown',
    };
  }

  void _openExpenses() {
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => LandlordExpenseManagementScreen(
          initialPropertyId: widget.propertyId,
        ),
      ),
    );
  }
}

class _AddUnitSheet extends StatefulWidget {
  const _AddUnitSheet({
    required this.propertyId,
    required this.propertyService,
    required this.scaffoldMessenger,
  });

  final String propertyId;
  final PropertyService propertyService;
  final ScaffoldMessengerState scaffoldMessenger;

  @override
  State<_AddUnitSheet> createState() => _AddUnitSheetState();
}

class _AddUnitSheetState extends State<_AddUnitSheet> {
  final _roomController = TextEditingController();
  final _rentController = TextEditingController();
  final _depositController = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  bool _isSaving = false;

  @override
  void dispose() {
    _roomController.dispose();
    _rentController.dispose();
    _depositController.dispose();
    super.dispose();
  }

  Future<void> _saveUnit() async {
    if (!_formKey.currentState!.validate()) return;

    final rentRupees = int.parse(_rentController.text.trim());
    final depositPaise = parseRupeesToPaise(_depositController.text.trim());
    if (depositPaise == null) {
      _formKey.currentState!.validate();
      return;
    }

    setState(() => _isSaving = true);
    try {
      await widget.propertyService.createUnit(
        propertyId: widget.propertyId,
        roomNumber: _roomController.text.trim(),
        baseRentRupees: rentRupees,
        securityDepositRequiredPaise: depositPaise,
      );
      if (!mounted) return;
      Navigator.pop(context);
      if (widget.scaffoldMessenger.mounted) {
        widget.scaffoldMessenger.showSnackBar(
          const SnackBar(content: Text('Unit added successfully.')),
        );
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      if (widget.scaffoldMessenger.mounted) {
        widget.scaffoldMessenger.showSnackBar(
          SnackBar(content: Text('Could not add unit: $error')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 560,
            maxHeight: MediaQuery.sizeOf(context).height * 0.9,
          ),
          child: Container(
            decoration: const BoxDecoration(
              color: OfferentlyDashboardColors.background,
              borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
            ),
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                20,
                12,
                20,
                MediaQuery.viewInsetsOf(context).bottom + 24,
              ),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(
                          color: OfferentlyDashboardColors.outlineVariant,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: OfferentlyDashboardColors.primaryContainer,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: const Icon(
                            Icons.meeting_room_outlined,
                            color: OfferentlyDashboardColors.surface,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Add a unit',
                                style: offerentlyDashboardTextStyle(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w700,
                                  color: OfferentlyDashboardColors.primary,
                                ),
                              ),
                              Text(
                                'Set rent and deposit for this unit',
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
                    const SizedBox(height: 22),
                    Text(
                      'UNIT DETAILS',
                      style: offerentlyDashboardTextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: OfferentlyDashboardColors.muted,
                        monospace: true,
                        letterSpacing: 0.8,
                      ),
                    ),
                    const SizedBox(height: 10),
                    _AddUnitField(
                      controller: _roomController,
                      label: 'Unit or room number',
                      hint: 'e.g. 101 or 2A',
                      icon: Icons.door_front_door_outlined,
                      textCapitalization: TextCapitalization.characters,
                      validator: (value) {
                        if (value == null || value.trim().isEmpty) {
                          return 'Enter a unit number';
                        }
                        if (value.trim().length > 40) {
                          return 'Unit number must be 40 characters or fewer';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 14),
                    _AddUnitField(
                      controller: _rentController,
                      label: 'Monthly rent',
                      hint: 'e.g. 8000',
                      icon: Icons.currency_rupee,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: false,
                      ),
                      validator: (value) {
                        final amount = int.tryParse(value?.trim() ?? '');
                        if (amount == null || amount <= 0) {
                          return 'Enter a valid monthly rent';
                        }
                        if (amount > 90071992547409) {
                          return 'Rent amount is too large';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 20),
                    Text(
                      'SECURITY DEPOSIT',
                      style: offerentlyDashboardTextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: OfferentlyDashboardColors.muted,
                        monospace: true,
                        letterSpacing: 0.8,
                      ),
                    ),
                    const SizedBox(height: 10),
                    _AddUnitField(
                      controller: _depositController,
                      label: 'Deposit for this unit',
                      hint: 'e.g. 16000.00',
                      icon: Icons.currency_rupee,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      helperText:
                          'This amount is used when a tenant is assigned. '
                          'Enter 0 if no deposit is required.',
                      validator: (value) {
                        if (parseRupeesToPaise(value?.trim() ?? '') == null) {
                          return 'Enter a valid amount with up to 2 decimal places';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 22),
                    FilledButton(
                      key: const Key('property-add-unit-submit'),
                      onPressed: _isSaving ? null : _saveUnit,
                      style: FilledButton.styleFrom(
                        backgroundColor:
                            OfferentlyDashboardColors.primaryContainer,
                        foregroundColor: OfferentlyDashboardColors.surface,
                        minimumSize: const Size.fromHeight(50),
                        shape: const StadiumBorder(),
                      ),
                      child: _isSaving
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: OfferentlyDashboardColors.surface,
                              ),
                            )
                          : Text(
                              'Save unit',
                              style: offerentlyDashboardTextStyle(
                                fontWeight: FontWeight.w600,
                                color: OfferentlyDashboardColors.surface,
                              ),
                            ),
                    ),
                    TextButton(
                      onPressed: _isSaving
                          ? null
                          : () => Navigator.pop(context),
                      child: Text(
                        'Cancel',
                        style: offerentlyDashboardTextStyle(
                          fontWeight: FontWeight.w600,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PropertyDetailNotice extends StatelessWidget {
  const _PropertyDetailNotice({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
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
    );
  }
}

class _PropertyHeroCard extends StatelessWidget {
  const _PropertyHeroCard({
    required this.name,
    required this.location,
    required this.propertyType,
    required this.occupancyLabel,
    required this.photoUrl,
    required this.amenities,
  });

  final String name;
  final String location;
  final String propertyType;
  final String occupancyLabel;
  final String photoUrl;
  final List<String> amenities;

  @override
  Widget build(BuildContext context) {
    return OfferentlyDashboardCard(
      padding: EdgeInsets.zero,
      borderRadius: 18,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 210,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (photoUrl.isNotEmpty)
                  Image.network(
                    photoUrl,
                    fit: BoxFit.cover,
                    errorBuilder: (context, error, stackTrace) =>
                        _propertyImagePlaceholder(),
                  )
                else
                  _propertyImagePlaceholder(),
                Positioned(
                  top: 14,
                  left: 14,
                  child: _PropertyDetailTag(
                    label: propertyType,
                    background: OfferentlyDashboardColors.surface,
                    foreground: OfferentlyDashboardColors.primary,
                  ),
                ),
                Positioned(
                  top: 14,
                  right: 14,
                  child: _PropertyDetailTag(
                    label: occupancyLabel,
                    background: OfferentlyDashboardColors.secondary,
                    foreground: OfferentlyDashboardColors.surface,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: offerentlyDashboardTextStyle(
                    fontSize: 25,
                    fontWeight: FontWeight.w700,
                    color: OfferentlyDashboardColors.primary,
                  ),
                ),
                if (location.isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      const Icon(
                        Icons.location_on_outlined,
                        size: 19,
                        color: OfferentlyDashboardColors.secondary,
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          location,
                          style: offerentlyDashboardTextStyle(
                            fontSize: 15,
                            color: OfferentlyDashboardColors.muted,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                if (amenities.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final amenity in amenities)
                        _PropertyDetailAmenity(label: amenity),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _propertyImagePlaceholder() {
    return Container(
      color: OfferentlyDashboardColors.surfaceContainer,
      alignment: Alignment.center,
      child: const Icon(
        Icons.apartment_outlined,
        size: 64,
        color: OfferentlyDashboardColors.secondary,
      ),
    );
  }
}

class _PropertySummaryCard extends StatelessWidget {
  const _PropertySummaryCard({
    required this.label,
    required this.value,
    this.valueColor = OfferentlyDashboardColors.primary,
    this.compact = false,
  });

  final String label;
  final String value;
  final Color valueColor;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 100),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
      decoration: offerentlyDashboardCardDecoration(
        color: OfferentlyDashboardColors.surface,
        radius: 16,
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
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: offerentlyDashboardTextStyle(
              fontSize: 11,
              color: OfferentlyDashboardColors.muted,
              monospace: true,
            ),
          ),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: offerentlyDashboardTextStyle(
              fontSize: compact ? 15 : 21,
              fontWeight: FontWeight.w700,
              color: valueColor,
              monospace: compact,
            ),
          ),
        ],
      ),
    );
  }
}

class _PropertyDetailTag extends StatelessWidget {
  const _PropertyDetailTag({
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
      constraints: const BoxConstraints(maxWidth: 170),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: offerentlyDashboardTextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: foreground,
          monospace: true,
        ),
      ),
    );
  }
}

class _PropertyDetailAmenity extends StatelessWidget {
  const _PropertyDetailAmenity({required this.label});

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
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: BoxDecoration(
        color: OfferentlyDashboardColors.surfaceLow,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: OfferentlyDashboardColors.primary),
          const SizedBox(width: 5),
          Text(
            label,
            style: offerentlyDashboardTextStyle(
              fontSize: 12,
              color: OfferentlyDashboardColors.muted,
            ),
          ),
        ],
      ),
    );
  }
}

class _PropertyUnitCard extends StatelessWidget {
  const _PropertyUnitCard({
    required this.roomNumber,
    required this.tenantName,
    required this.rent,
    required this.deposit,
    required this.occupied,
    required this.paymentStatus,
    required this.onTap,
    required this.onAssignTenant,
  });

  final String roomNumber;
  final String? tenantName;
  final String rent;
  final String deposit;
  final bool occupied;
  final String paymentStatus;
  final VoidCallback onTap;
  final VoidCallback? onAssignTenant;

  @override
  Widget build(BuildContext context) {
    final statusColor = switch (paymentStatus) {
      'Paid' => OfferentlyDashboardColors.successText,
      'Due' || 'Overdue' => OfferentlyDashboardColors.errorText,
      'In review' => OfferentlyDashboardColors.secondary,
      _ => OfferentlyDashboardColors.muted,
    };
    final statusBackground = switch (paymentStatus) {
      'Paid' => OfferentlyDashboardColors.successBackground,
      'Due' || 'Overdue' => OfferentlyDashboardColors.errorBackground,
      'In review' => OfferentlyDashboardColors.primaryContainer.withValues(
        alpha: 0.12,
      ),
      _ => OfferentlyDashboardColors.surfaceLow,
    };

    return OfferentlyDashboardCard(
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 14),
      borderRadius: 16,
      onTap: onTap,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 5,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Unit $roomNumber',
                      style: offerentlyDashboardTextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: OfferentlyDashboardColors.primary,
                      ),
                    ),
                    _PropertyDetailTag(
                      label: paymentStatus,
                      background: occupied
                          ? statusBackground
                          : OfferentlyDashboardColors.surfaceLow,
                      foreground: occupied
                          ? statusColor
                          : OfferentlyDashboardColors.muted,
                    ),
                  ],
                ),
                if (occupied && tenantName?.isNotEmpty == true) ...[
                  const SizedBox(height: 7),
                  Text.rich(
                    TextSpan(
                      style: offerentlyDashboardTextStyle(
                        fontSize: 14,
                        color: OfferentlyDashboardColors.muted,
                      ),
                      children: [
                        const TextSpan(text: 'Tenant: '),
                        TextSpan(
                          text: tenantName,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            color: OfferentlyDashboardColors.text,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 7),
                Text(
                  '$rent /mo',
                  style: offerentlyDashboardTextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: OfferentlyDashboardColors.primary,
                    monospace: true,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  deposit,
                  style: offerentlyDashboardTextStyle(
                    fontSize: 12,
                    color: OfferentlyDashboardColors.muted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (!occupied)
            OutlinedButton(
              key: Key('assign-tenant-$roomNumber'),
              onPressed: onAssignTenant,
              style: OutlinedButton.styleFrom(
                foregroundColor: OfferentlyDashboardColors.primary,
                side: const BorderSide(
                  color: OfferentlyDashboardColors.primaryContainer,
                ),
                shape: const StadiumBorder(),
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              child: const Text('Assign Tenant'),
            )
          else
            Container(
              width: 40,
              height: 40,
              decoration: const BoxDecoration(
                color: OfferentlyDashboardColors.surfaceLow,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.chevron_right,
                color: OfferentlyDashboardColors.primary,
              ),
            ),
        ],
      ),
    );
  }
}

class _PropertyEmptyUnitsCard extends StatelessWidget {
  const _PropertyEmptyUnitsCard({required this.onAddUnit});

  final VoidCallback onAddUnit;

  @override
  Widget build(BuildContext context) {
    return OfferentlyDashboardCard(
      child: Column(
        children: [
          const Icon(
            Icons.meeting_room_outlined,
            size: 42,
            color: OfferentlyDashboardColors.secondary,
          ),
          const SizedBox(height: 8),
          Text(
            'No units added yet.',
            style: offerentlyDashboardTextStyle(
              color: OfferentlyDashboardColors.muted,
            ),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: onAddUnit,
            icon: const Icon(Icons.add),
            label: const Text('Add First Unit'),
          ),
        ],
      ),
    );
  }
}

class _AddUnitField extends StatelessWidget {
  const _AddUnitField({
    required this.controller,
    required this.label,
    required this.hint,
    required this.icon,
    required this.validator,
    this.keyboardType,
    this.textCapitalization = TextCapitalization.none,
    this.helperText,
  });

  final TextEditingController controller;
  final String label;
  final String hint;
  final IconData icon;
  final String? Function(String?) validator;
  final TextInputType? keyboardType;
  final TextCapitalization textCapitalization;
  final String? helperText;

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      keyboardType: keyboardType,
      textCapitalization: textCapitalization,
      validator: validator,
      style: offerentlyDashboardTextStyle(
        fontSize: 14,
        color: OfferentlyDashboardColors.text,
      ),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        helperText: helperText,
        prefixIcon: Icon(
          icon,
          color: OfferentlyDashboardColors.secondary,
          size: 20,
        ),
        filled: true,
        fillColor: OfferentlyDashboardColors.surface,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 16,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(
            color: OfferentlyDashboardColors.primary.withValues(alpha: 0.15),
          ),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(
            color: OfferentlyDashboardColors.primary.withValues(alpha: 0.15),
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(
            color: OfferentlyDashboardColors.secondary,
            width: 1.5,
          ),
        ),
      ),
    );
  }
}
