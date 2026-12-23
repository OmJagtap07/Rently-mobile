import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../../models/landlord_profile.dart';
import '../../services/landlord_payment_profile_repository.dart';
import '../offerently_dashboard_design.dart';

class LandlordPaymentSettingsScreen extends StatefulWidget {
  const LandlordPaymentSettingsScreen({
    required this.landlordId,
    this.repository,
    super.key,
  });

  final String landlordId;
  final LandlordPaymentProfileRepository? repository;

  @override
  State<LandlordPaymentSettingsScreen> createState() =>
      _LandlordPaymentSettingsScreenState();
}

class _LandlordPaymentSettingsScreenState
    extends State<LandlordPaymentSettingsScreen> {
  late final LandlordPaymentProfileRepository _repository =
      widget.repository ?? FirebaseLandlordPaymentProfileRepository();
  final _formKey = GlobalKey<FormState>();
  final _upiIdController = TextEditingController();
  final _payeeNameController = TextEditingController();
  late Stream<LandlordProfile?> _profileStream;
  bool _fieldsInitialized = false;
  bool _isSaving = false;
  String? _saveError;

  @override
  void initState() {
    super.initState();
    _watchProfile();
  }

  @override
  void dispose() {
    _upiIdController.dispose();
    _payeeNameController.dispose();
    super.dispose();
  }

  void _watchProfile() {
    try {
      _profileStream = _repository.watchLandlordProfile(widget.landlordId);
    } on StateError catch (error, stackTrace) {
      _profileStream = Stream<LandlordProfile?>.error(error, stackTrace);
    }
  }

  void _retry() {
    setState(_watchProfile);
  }

  Future<void> _save() async {
    if (_isSaving || !(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _isSaving = true;
      _saveError = null;
    });
    try {
      await _repository.savePaymentDetails(
        landlordId: widget.landlordId,
        upiId: _upiIdController.text,
        upiPayeeName: _payeeNameController.text,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Payment details saved.')));
    } on FirebaseException catch (error) {
      if (mounted) {
        setState(() => _saveError = error.message ?? error.code);
      }
    } on ArgumentError catch (error) {
      if (mounted) setState(() => _saveError = error.message.toString());
    } on StateError catch (error) {
      if (mounted) setState(() => _saveError = error.message);
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  String? _validateUpiId(String? value) {
    final trimmed = value?.trim() ?? '';
    final payeeName = _payeeNameController.text.trim();
    if (trimmed.isEmpty && payeeName.isEmpty) return null;
    return validateLandlordUpiId(trimmed);
  }

  String? _validatePayeeName(String? value) {
    final trimmed = value?.trim() ?? '';
    final upiId = _upiIdController.text.trim();
    if (trimmed.isEmpty && upiId.isEmpty) return null;
    return validateUpiPayeeName(trimmed);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('UPI payment settings')),
      body: StreamBuilder<LandlordProfile?>(
        stream: _profileStream,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Could not load your landlord profile.'),
                    const SizedBox(height: 8),
                    Text(
                      snapshot.error.toString(),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                    TextButton(
                      key: const Key('retry-landlord-payment-settings'),
                      onPressed: _retry,
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            );
          }
          if (snapshot.connectionState == ConnectionState.waiting &&
              !snapshot.hasData) {
            return const Center(
              child: CircularProgressIndicator(
                key: Key('landlord-payment-settings-loading'),
              ),
            );
          }
          final profile = snapshot.data;
          if (profile == null) {
            return const Center(child: Text('Landlord profile unavailable.'));
          }
          if (!_fieldsInitialized) {
            _upiIdController.text = profile.upiId;
            _payeeNameController.text = profile.upiPayeeName;
            _fieldsInitialized = true;
          }

          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  OfferentlyDashboardCard(
                    child: Form(
                      key: _formKey,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'Rent payment details',
                            style: offerentlyDashboardTextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: OfferentlyDashboardColors.primary,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Tenants with an active lease can use these details '
                            'to pay rent by UPI.',
                            style: offerentlyDashboardTextStyle(
                              fontSize: 13,
                              color: OfferentlyDashboardColors.muted,
                            ),
                          ),
                          const SizedBox(height: 18),
                          TextFormField(
                            key: const Key('landlord-profile-upi-id'),
                            controller: _upiIdController,
                            enabled: !_isSaving,
                            keyboardType: TextInputType.emailAddress,
                            autocorrect: false,
                            decoration: const InputDecoration(
                              labelText: 'UPI ID',
                              hintText: 'name@bank',
                              border: OutlineInputBorder(),
                            ),
                            validator: _validateUpiId,
                          ),
                          const SizedBox(height: 12),
                          TextFormField(
                            key: const Key('landlord-profile-upi-payee-name'),
                            controller: _payeeNameController,
                            enabled: !_isSaving,
                            textCapitalization: TextCapitalization.words,
                            maxLength: 100,
                            decoration: const InputDecoration(
                              labelText: 'UPI payee name',
                              border: OutlineInputBorder(),
                            ),
                            validator: _validatePayeeName,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Leave both UPI fields blank to remove payment '
                            'details. Your onboarding phone number is shared '
                            'only with tenants who have an active lease.',
                            style: offerentlyDashboardTextStyle(
                              fontSize: 12,
                              color: OfferentlyDashboardColors.muted,
                            ),
                          ),
                          if (_saveError != null) ...[
                            const SizedBox(height: 12),
                            Text(
                              _saveError!,
                              key: const Key('landlord-payment-settings-error'),
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                          ],
                          const SizedBox(height: 18),
                          FilledButton(
                            key: const Key('save-landlord-payment-settings'),
                            onPressed: _isSaving ? null : _save,
                            child: Text(
                              _isSaving ? 'Saving…' : 'Save payment details',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
