import 'dart:async';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/tenant_join_application.dart';
import '../../services/tenant_invite_links.dart';
import '../offerently_dashboard_design.dart';

typedef ResolveTenantProperty = Future<Map<String, dynamic>> Function(
  String propertyCode,
);
typedef SubmitTenantApplication = Future<String> Function(
  String propertyId,
  TenantJoinApplication application,
);

class TenantJoinPropertyScreen extends StatefulWidget {
  const TenantJoinPropertyScreen({
    required this.resolveProperty,
    required this.submitApplication,
    this.initialTenantName = '',
    this.initialTenantPhone = '',
    this.initialJoinCode,
    this.onInitialJoinCodeApplied,
    super.key,
  });

  final ResolveTenantProperty resolveProperty;
  final SubmitTenantApplication submitApplication;
  final String initialTenantName;
  final String initialTenantPhone;
  final String? initialJoinCode;
  final ValueChanged<String>? onInitialJoinCodeApplied;

  @override
  State<TenantJoinPropertyScreen> createState() =>
      _TenantJoinPropertyScreenState();
}

class _TenantJoinPropertyScreenState extends State<TenantJoinPropertyScreen> {
  final _codeController = TextEditingController();
  String? _autoOpenedInviteCode;
  String? _errorText;
  bool _isResolving = false;

  @override
  void initState() {
    super.initState();
    _applyInitialJoinCode();
  }

  @override
  void didUpdateWidget(covariant TenantJoinPropertyScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialJoinCode != widget.initialJoinCode) {
      _applyInitialJoinCode();
    }
  }

  void _applyInitialJoinCode() {
    final code = widget.initialJoinCode?.trim().toUpperCase();
    if (code == null || !isValidTenantJoinCode(code)) return;
    _codeController.text = code;
    if (_autoOpenedInviteCode == code) return;
    _autoOpenedInviteCode = code;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.initialJoinCode?.trim().toUpperCase() == code) {
        unawaited(_continueToApplication());
      }
    });
  }

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _continueToApplication() async {
    if (_isResolving) return;
    final code = _codeController.text.trim().toUpperCase();
    if (code.isEmpty) {
      setState(
        () => _errorText = 'Enter the property code from your landlord.',
      );
      return;
    }

    setState(() {
      _errorText = null;
      _isResolving = true;
    });

    late final Map<String, dynamic> property;
    try {
      property = await widget.resolveProperty(code);
    } on FirebaseFunctionsException catch (error) {
      if (!mounted) return;
      setState(() {
        _isResolving = false;
        _errorText = _callableErrorMessage(
          error,
          'Could not verify that code.',
        );
      });
      return;
    } on StateError catch (error) {
      if (!mounted) return;
      setState(() {
        _isResolving = false;
        _errorText = error.message.toString();
      });
      return;
    }

    if (!mounted) return;
    final propertyId = property['propertyId'];
    if (propertyId is! String || propertyId.trim().isEmpty) {
      setState(() {
        _isResolving = false;
        _errorText = 'The property code could not be verified.';
      });
      return;
    }

    setState(() => _isResolving = false);
    final applicationRoute = Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => TenantRentApplicationScreen(
          property: property,
          initialTenantName: widget.initialTenantName,
          initialTenantPhone: widget.initialTenantPhone,
          onSubmit: widget.submitApplication,
        ),
      ),
    );
    if (_autoOpenedInviteCode != null) {
      widget.onInitialJoinCodeApplied?.call(_autoOpenedInviteCode!);
    }
    final submitted = await applicationRoute;

    if (!mounted) return;
    if (submitted == true) {
      _codeController.clear();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Application submitted to the landlord.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: OfferentlyDashboardColors.surfaceLow,
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.verified_user_outlined,
                      size: 16,
                      color: OfferentlyDashboardColors.secondary,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'TENANT APPLICATION',
                      style: offerentlyDashboardTextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 1.3,
                        color: OfferentlyDashboardColors.primary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Find & Apply for Your Unit',
              style: offerentlyDashboardTextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w700,
                color: OfferentlyDashboardColors.primary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Enter the property code shared by your landlord to view the '
              'property and start your rental application.',
              style: offerentlyDashboardTextStyle(
                fontSize: 16,
                color: OfferentlyDashboardColors.muted,
              ),
            ),
            const SizedBox(height: 20),
            OfferentlyDashboardCard(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Property Code',
                    style: offerentlyDashboardTextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: OfferentlyDashboardColors.text,
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('tenant-property-code'),
                    controller: _codeController,
                    enabled: !_isResolving,
                    textCapitalization: TextCapitalization.characters,
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9]')),
                      LengthLimitingTextInputFormatter(8),
                      _UpperCaseTextFormatter(),
                    ],
                    onChanged: (_) {
                      if (_errorText != null) {
                        setState(() => _errorText = null);
                      }
                    },
                    decoration: InputDecoration(
                      hintText: 'Enter the 8-character code',
                      prefixIcon: const Icon(Icons.key_outlined),
                      errorText: _errorText,
                      filled: true,
                      fillColor: OfferentlyDashboardColors.surface,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: const BorderSide(
                          color: OfferentlyDashboardColors.outlineVariant,
                        ),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: const BorderSide(
                          color: OfferentlyDashboardColors.outlineVariant,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    key: const Key('tenant-continue-to-application'),
                    onPressed: _isResolving ? null : _continueToApplication,
                    icon: _isResolving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.arrow_forward),
                    label: Text(
                      _isResolving ? 'Verifying code...' : 'Continue to Apply',
                    ),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                      backgroundColor:
                          OfferentlyDashboardColors.primaryContainer,
                      foregroundColor: OfferentlyDashboardColors.surface,
                      shape: const StadiumBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: _isResolving
                        ? null
                        : () => ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Ask your landlord to share the property code '
                                'with you.',
                              ),
                            ),
                          ),
                    child: const Text("Don't have a code? Ask your landlord"),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),
            Text(
              'How it works',
              style: offerentlyDashboardTextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: OfferentlyDashboardColors.text,
              ),
            ),
            const SizedBox(height: 12),
            OfferentlyDashboardCard(
              color: OfferentlyDashboardColors.surfaceLow,
              child: const Column(
                children: [
                  _ApplicationStep(
                    number: '1',
                    title: 'Enter property code',
                    description:
                        'Use the invite code shared by your landlord or '
                        'property manager.',
                    active: true,
                  ),
                  SizedBox(height: 18),
                  _ApplicationStep(
                    number: '2',
                    title: 'Fill application details',
                    description:
                        'Share your contact details, household size and '
                        'preferred move-in date.',
                  ),
                  SizedBox(height: 18),
                  _ApplicationStep(
                    number: '3',
                    title: 'Get reviewed by landlord',
                    description:
                        'The landlord will review your application and '
                        'follow up about the available unit.',
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class TenantRentApplicationScreen extends StatefulWidget {
  const TenantRentApplicationScreen({
    required this.property,
    required this.onSubmit,
    this.initialTenantName = '',
    this.initialTenantPhone = '',
    super.key,
  });

  final Map<String, dynamic> property;
  final SubmitTenantApplication onSubmit;
  final String initialTenantName;
  final String initialTenantPhone;

  @override
  State<TenantRentApplicationScreen> createState() =>
      _TenantRentApplicationScreenState();
}

class _TenantRentApplicationScreenState
    extends State<TenantRentApplicationScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _phoneController;
  final _organizationController = TextEditingController();
  final _messageController = TextEditingController();
  late DateTime _moveInDate;
  String _peopleStaying = '1';
  String _occupation = 'working_professional';
  bool _isSubmitting = false;
  bool _isSubmitted = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.initialTenantName);
    _phoneController = TextEditingController(
      text: _normalizePhone(widget.initialTenantPhone),
    );
    final now = DateTime.now();
    _moveInDate = DateTime(now.year, now.month + 1, 1);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    _organizationController.dispose();
    _messageController.dispose();
    super.dispose();
  }

  String get _organizationLabel =>
      _occupation == 'student' ? 'College / University Name' : 'Company Name';

  String get _organizationHint => _occupation == 'student'
      ? 'e.g. College or university'
      : 'e.g. Company name';

  Future<void> _selectMoveInDate() async {
    final now = DateTime.now();
    final selectedDate = await showDatePicker(
      context: context,
      initialDate: _moveInDate.isBefore(DateUtils.dateOnly(now))
          ? DateUtils.dateOnly(now)
          : _moveInDate,
      firstDate: DateUtils.dateOnly(now),
      lastDate: DateTime(now.year + 5),
    );
    if (selectedDate != null && mounted) {
      setState(() => _moveInDate = DateUtils.dateOnly(selectedDate));
    }
  }

  Future<void> _submit() async {
    if (_isSubmitting || _isSubmitted || !_formKey.currentState!.validate()) {
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorText = null;
    });

    final application = TenantJoinApplication(
      fullName: _nameController.text.trim(),
      phoneNumber: _phoneController.text.trim(),
      peopleStaying: _peopleStaying,
      expectedMoveInDate: _formatDate(_moveInDate),
      occupation: _occupation,
      organizationName: _organizationController.text.trim(),
      message: _messageController.text.trim(),
    );

    try {
      final propertyId = widget.property['propertyId'];
      if (propertyId is! String || propertyId.trim().isEmpty) {
        throw StateError('The selected property is no longer available.');
      }
      await widget.onSubmit(propertyId, application);
      if (mounted) setState(() => _isSubmitted = true);
    } on FirebaseFunctionsException catch (error) {
      if (mounted) {
        setState(
          () => _errorText = _callableErrorMessage(
            error,
            'Could not submit your application.',
          ),
        );
      }
    } on StateError catch (error) {
      if (mounted) setState(() => _errorText = error.message.toString());
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final propertyName = _stringProperty('name', 'Rental property');
    final propertyAddress = _stringProperty('address', 'Address not provided');

    return Scaffold(
      backgroundColor: OfferentlyDashboardColors.background,
      appBar: AppBar(
        backgroundColor: OfferentlyDashboardColors.surfaceLow,
        foregroundColor: OfferentlyDashboardColors.text,
        elevation: 0,
        titleSpacing: 0,
        title: Text(
          'Apply for Rent',
          style: offerentlyDashboardTextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: OfferentlyDashboardColors.text,
          ),
        ),
        actions: [
          Container(
            margin: const EdgeInsets.only(right: 16),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: OfferentlyDashboardColors.primaryContainer.withValues(
                alpha: 0.1,
              ),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: const BoxDecoration(
                    color: OfferentlyDashboardColors.secondary,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 5),
                Text(
                  'Rently',
                  style: offerentlyDashboardTextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: OfferentlyDashboardColors.primary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
            children: [
              _buildPropertySummary(propertyName, propertyAddress),
              const SizedBox(height: 24),
              _buildSectionTitle('Number of People Staying'),
              const SizedBox(height: 10),
              Row(
                children: [
                  for (final people in const ['1', '2', '3', '4+'])
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: _ChoiceTile(
                          key: Key('tenant-people-$people'),
                          label: people,
                          selected: _peopleStaying == people,
                          onTap: _isSubmitted
                              ? null
                              : () => setState(() => _peopleStaying = people),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 24),
              _buildSectionTitle('Expected Move-in Date'),
              const SizedBox(height: 10),
              OutlinedButton(
                key: const Key('tenant-application-move-in-date'),
                onPressed: _isSubmitted ? null : _selectMoveInDate,
                style: OutlinedButton.styleFrom(
                  alignment: Alignment.centerLeft,
                  minimumSize: const Size.fromHeight(52),
                  foregroundColor: OfferentlyDashboardColors.text,
                  backgroundColor: OfferentlyDashboardColors.surface,
                  side: const BorderSide(
                    color: OfferentlyDashboardColors.outlineVariant,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: Row(
                  children: [
                    Text(_formatDisplayDate(_moveInDate)),
                    const Spacer(),
                    const Icon(Icons.calendar_today_outlined, size: 20),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              _buildSectionTitle('Occupation'),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: OfferentlyDashboardColors.surfaceLow,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: OfferentlyDashboardColors.outlineVariant.withValues(
                      alpha: 0.55,
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: _OccupationChoice(
                        label: 'Working Professional\n(Job)',
                        selected: _occupation == 'working_professional',
                        onTap: _isSubmitted
                            ? null
                            : () => setState(
                                () => _occupation = 'working_professional',
                              ),
                      ),
                    ),
                    Expanded(
                      child: _OccupationChoice(
                        label: 'Student',
                        selected: _occupation == 'student',
                        onTap: _isSubmitted
                            ? null
                            : () => setState(() => _occupation = 'student'),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              _buildFieldLabel('$_organizationLabel (Optional)'),
              const SizedBox(height: 6),
              TextFormField(
                key: const Key('tenant-application-organization'),
                controller: _organizationController,
                enabled: !_isSubmitted,
                maxLength: 120,
                decoration: _inputDecoration(hintText: _organizationHint),
                textCapitalization: TextCapitalization.words,
              ),
              const SizedBox(height: 16),
              _buildSectionTitle('Contact Details'),
              const SizedBox(height: 8),
              _buildFieldLabel('Full Name'),
              const SizedBox(height: 6),
              TextFormField(
                key: const Key('tenant-application-full-name'),
                controller: _nameController,
                enabled: !_isSubmitted,
                maxLength: 100,
                textCapitalization: TextCapitalization.words,
                decoration: _inputDecoration(hintText: 'Enter your full name'),
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'Enter your full name'
                    : null,
              ),
              const SizedBox(height: 8),
              _buildFieldLabel('Phone Number'),
              const SizedBox(height: 6),
              TextFormField(
                key: const Key('tenant-application-phone'),
                controller: _phoneController,
                enabled: !_isSubmitted,
                keyboardType: TextInputType.phone,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(10),
                ],
                maxLength: 10,
                decoration: _inputDecoration(
                  hintText: '98765 43210',
                  prefixText: '+91  ',
                ),
                validator: (value) =>
                    value == null || !RegExp(r'^\d{10}$').hasMatch(value.trim())
                    ? 'Enter a valid 10-digit phone number'
                    : null,
              ),
              const SizedBox(height: 16),
              _buildSectionTitle('Note to Landlord'),
              const SizedBox(height: 8),
              TextFormField(
                key: const Key('tenant-application-note'),
                controller: _messageController,
                enabled: !_isSubmitted,
                maxLength: 1000,
                minLines: 4,
                maxLines: 4,
                textCapitalization: TextCapitalization.sentences,
                decoration: _inputDecoration(
                  hintText: 'Introduce yourself or mention any preferences...',
                ),
              ),
              if (_errorText != null) ...[
                const SizedBox(height: 8),
                Text(
                  _errorText!,
                  key: const Key('tenant-application-error'),
                  style: offerentlyDashboardTextStyle(
                    fontSize: 13,
                    color: OfferentlyDashboardColors.errorText,
                  ),
                ),
              ],
              if (_isSubmitted) ...[
                const SizedBox(height: 16),
                OfferentlyDashboardCard(
                  color: OfferentlyDashboardColors.successBackground,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.check_circle_outline,
                        color: OfferentlyDashboardColors.successText,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Application Submitted',
                              style: offerentlyDashboardTextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                                color: OfferentlyDashboardColors.primary,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'The landlord will review your details and '
                              'reach out shortly.',
                              style: offerentlyDashboardTextStyle(
                                fontSize: 13,
                                color: OfferentlyDashboardColors.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton.icon(
            key: const Key('tenant-application-submit'),
            onPressed: _isSubmitting || _isSubmitted ? null : _submit,
            icon: _isSubmitting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(_isSubmitted ? Icons.check : Icons.arrow_forward),
            label: Text(
              _isSubmitting
                  ? 'Submitting...'
                  : _isSubmitted
                  ? 'Application Sent'
                  : 'Submit Application',
            ),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
              backgroundColor: _isSubmitted
                  ? OfferentlyDashboardColors.secondary
                  : OfferentlyDashboardColors.primaryContainer,
              foregroundColor: OfferentlyDashboardColors.surface,
              shape: const StadiumBorder(),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPropertySummary(String propertyName, String address) {
    return OfferentlyDashboardCard(
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: OfferentlyDashboardColors.surfaceLow,
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(
              Icons.apartment_outlined,
              size: 30,
              color: OfferentlyDashboardColors.primary,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  propertyName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: offerentlyDashboardTextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: OfferentlyDashboardColors.text,
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    const Icon(
                      Icons.location_on_outlined,
                      size: 15,
                      color: OfferentlyDashboardColors.secondary,
                    ),
                    const SizedBox(width: 3),
                    Expanded(
                      child: Text(
                        address,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: offerentlyDashboardTextStyle(
                          fontSize: 13,
                          color: OfferentlyDashboardColors.muted,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Unit and rent details are confirmed after landlord review.',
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

  Widget _buildSectionTitle(String title) => Text(
    title,
    style: offerentlyDashboardTextStyle(
      fontSize: 16,
      fontWeight: FontWeight.w600,
      color: OfferentlyDashboardColors.text,
    ),
  );

  Widget _buildFieldLabel(String label) => Text(
    label,
    style: offerentlyDashboardTextStyle(
      fontSize: 13,
      color: OfferentlyDashboardColors.muted,
    ),
  );

  InputDecoration _inputDecoration({
    required String hintText,
    String? prefixText,
  }) => InputDecoration(
    hintText: hintText,
    prefixText: prefixText,
    filled: true,
    fillColor: OfferentlyDashboardColors.surface,
    counterText: '',
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(
        color: OfferentlyDashboardColors.outlineVariant,
      ),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(
        color: OfferentlyDashboardColors.outlineVariant,
      ),
    ),
  );

  String _stringProperty(String key, String fallback) {
    final value = widget.property[key];
    return value is String && value.trim().isNotEmpty ? value.trim() : fallback;
  }
}

class _ApplicationStep extends StatelessWidget {
  const _ApplicationStep({
    required this.number,
    required this.title,
    required this.description,
    this.active = false,
  });

  final String number;
  final String title;
  final String description;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final circleColor = active
        ? OfferentlyDashboardColors.primaryContainer
        : OfferentlyDashboardColors.surface;
    final textColor = active
        ? OfferentlyDashboardColors.surface
        : OfferentlyDashboardColors.primary;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 34,
          height: 34,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: circleColor,
            shape: BoxShape.circle,
            border: active
                ? null
                : Border.all(color: OfferentlyDashboardColors.outlineVariant),
          ),
          child: Text(
            number,
            style: offerentlyDashboardTextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: textColor,
            ),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: offerentlyDashboardTextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: OfferentlyDashboardColors.text,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                description,
                style: offerentlyDashboardTextStyle(
                  fontSize: 13,
                  color: OfferentlyDashboardColors.muted,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ChoiceTile extends StatelessWidget {
  const _ChoiceTile({
    required this.label,
    required this.selected,
    required this.onTap,
    super.key,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: '$label people staying',
      child: Material(
        color: selected
            ? OfferentlyDashboardColors.primaryContainer
            : OfferentlyDashboardColors.surface,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            height: 52,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: selected
                    ? OfferentlyDashboardColors.primaryContainer
                    : OfferentlyDashboardColors.outlineVariant,
              ),
            ),
            child: Text(
              label,
              style: offerentlyDashboardTextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: selected
                    ? OfferentlyDashboardColors.surface
                    : OfferentlyDashboardColors.text,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _OccupationChoice extends StatelessWidget {
  const _OccupationChoice({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected
          ? OfferentlyDashboardColors.primaryContainer
          : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: offerentlyDashboardTextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: selected
                  ? OfferentlyDashboardColors.surface
                  : OfferentlyDashboardColors.muted,
            ),
          ),
        ),
      ),
    );
  }
}

class _UpperCaseTextFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final upperCase = newValue.text.toUpperCase();
    return newValue.copyWith(
      text: upperCase,
      selection: newValue.selection,
      composing: TextRange.empty,
    );
  }
}

String _normalizePhone(String value) {
  var digits = value.replaceAll(RegExp(r'\D'), '');
  if (digits.length == 12 && digits.startsWith('91')) {
    digits = digits.substring(2);
  }
  return digits.length <= 10 ? digits : digits.substring(digits.length - 10);
}

String _formatDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

String _formatDisplayDate(DateTime date) =>
    '${date.day.toString().padLeft(2, '0')}/'
    '${date.month.toString().padLeft(2, '0')}/'
    '${date.year.toString().padLeft(4, '0')}';

String _callableErrorMessage(
  FirebaseFunctionsException error,
  String fallback,
) {
  final message = error.message?.trim();
  if (message != null && message.isNotEmpty) return message;
  return switch (error.code) {
    'unauthenticated' => 'Sign in again before submitting your application.',
    'permission-denied' => 'Your account cannot submit this application.',
    'failed-precondition' =>
      'Your account or the property is not ready for an application.',
    'not-found' => 'No active property matches this code.',
    'invalid-argument' => 'Check the application details and try again.',
    _ => fallback,
  };
}
