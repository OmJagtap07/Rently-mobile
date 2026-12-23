import 'package:flutter/material.dart';

import '../../services/billing_cycle_settings_repository.dart';

class LandlordBillingCycleSettingsSheet extends StatefulWidget {
  const LandlordBillingCycleSettingsSheet({
    required this.repository,
    super.key,
  });

  final BillingCycleSettingsRepository repository;

  @override
  State<LandlordBillingCycleSettingsSheet> createState() =>
      _LandlordBillingCycleSettingsSheetState();
}

class _LandlordBillingCycleSettingsSheetState
    extends State<LandlordBillingCycleSettingsSheet> {
  late final Future<BillingCycleSettings> _settingsFuture = widget.repository
      .load();
  int _draftDay = BillingCycleSettings.defaults.draftDay;
  int _sendDay = BillingCycleSettings.defaults.sendDay;
  bool _initialized = false;
  bool _saving = false;
  String? _error;

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.repository.save(draftDay: _draftDay, sendDay: _sendDay);
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) setState(() => _error = 'Could not save settings: $error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _daySelector({
    required String keyName,
    required String label,
    required int value,
    required ValueChanged<int?> onChanged,
  }) {
    return DropdownButtonFormField<int>(
      key: Key(keyName),
      initialValue: value,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
      items: [
        for (var day = 1; day <= 31; day++)
          DropdownMenuItem(value: day, child: Text('Day $day')),
      ],
      onChanged: _saving ? null : onChanged,
    );
  }

  Widget _buildForm(BillingCycleSettings settings) {
    if (!_initialized) {
      _draftDay = settings.draftDay;
      _sendDay = settings.sendDay;
      _initialized = true;
    }
    return ListView(
      shrinkWrap: true,
      padding: EdgeInsets.fromLTRB(
        20,
        16,
        20,
        MediaQuery.viewInsetsOf(context).bottom + 20,
      ),
      children: [
        Text(
          'Automatic billing schedule',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        const Text(
          'Draft day prepares next month’s rent-only drafts. You can add '
          'electricity, maintenance, and other extras before send day. Send '
          'day finalizes and notifies tenants about that month’s drafts.',
        ),
        const SizedBox(height: 8),
        const Text(
          'If a draft is missing on send day, the system creates and sends a '
          'rent-only bill using the current lease rent. Days 29–31 run on the '
          'last calendar day when a month is shorter. Time zone: Asia/Kolkata.',
        ),
        const SizedBox(height: 20),
        _daySelector(
          keyName: 'billing-cycle-draft-day',
          label: 'Draft day',
          value: _draftDay,
          onChanged: (value) {
            if (value != null) setState(() => _draftDay = value);
          },
        ),
        const SizedBox(height: 14),
        _daySelector(
          keyName: 'billing-cycle-send-day',
          label: 'Send day',
          value: _sendDay,
          onChanged: (value) {
            if (value != null) setState(() => _sendDay = value);
          },
        ),
        if (!settings.configured) ...[
          const SizedBox(height: 12),
          const Text(
            'Saving enables automatic bill creation and sending for this '
            'landlord account.',
          ),
        ],
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(
            _error!,
            key: const Key('billing-cycle-settings-error'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
        const SizedBox(height: 20),
        FilledButton(
          key: const Key('save-billing-cycle-settings'),
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving…' : 'Save schedule'),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: FutureBuilder<BillingCycleSettings>(
        future: _settingsFuture,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Could not load billing-cycle settings.'),
                  const SizedBox(height: 8),
                  Text(snapshot.error.toString()),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    child: const Text('Close'),
                  ),
                ],
              ),
            );
          }
          if (!snapshot.hasData) {
            return const Padding(
              padding: EdgeInsets.all(40),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          return _buildForm(snapshot.data!);
        },
      ),
    );
  }
}
