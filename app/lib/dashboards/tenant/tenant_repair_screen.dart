import 'package:flutter/material.dart';

class TenantRepairScreen extends StatelessWidget {
  const TenantRepairScreen({
    required this.propertyName,
    required this.unitLabel,
    required this.landlordName,
    required this.phone,
    required this.onCall,
    required this.onWhatsApp,
    this.address,
    this.contactError,
    this.embedded = false,
    super.key,
  });

  final String propertyName;
  final String unitLabel;
  final String landlordName;
  final String phone;
  final String? address;
  final String? contactError;
  final VoidCallback onCall;
  final VoidCallback onWhatsApp;
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasLandlordContact = phone.trim().isNotEmpty;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !embedded,
        title: const Text('Repair'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  CircleAvatar(
                    radius: 32,
                    backgroundColor: theme.colorScheme.primaryContainer,
                    child: Icon(
                      Icons.build_outlined,
                      size: 32,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Repair requests are being upgraded',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleLarge,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'For now, report repair or maintenance issues directly '
                    'to your landlord. Include a short description and a '
                    'photo when you message them.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Chip(
                    avatar: Icon(
                      Icons.circle,
                      size: 9,
                      color: theme.colorScheme.secondary,
                    ),
                    label: const Text(
                      'Request tracker temporarily unavailable',
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'REPORT AN ISSUE',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      letterSpacing: 1.2,
                    ),
                  ),
                  const SizedBox(height: 14),
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                    tileColor: theme.colorScheme.surfaceContainerLow,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    leading: CircleAvatar(
                      backgroundColor: theme.colorScheme.primaryContainer,
                      child: Icon(
                        Icons.person_outline,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                    title: Text(landlordName),
                    subtitle: Text(
                      [
                        propertyName,
                        unitLabel,
                        if (address != null && address!.trim().isNotEmpty)
                          address!.trim(),
                      ].join(' · '),
                    ),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    key: const Key('tenant-repair-call-landlord'),
                    onPressed: hasLandlordContact ? onCall : null,
                    icon: const Icon(Icons.call_outlined),
                    label: const Text('Call landlord'),
                  ),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    key: const Key('tenant-repair-whatsapp-landlord'),
                    onPressed: hasLandlordContact ? onWhatsApp : null,
                    icon: const Icon(Icons.chat_outlined),
                    label: const Text('WhatsApp landlord'),
                  ),
                  if (!hasLandlordContact) ...[
                    const SizedBox(height: 8),
                    Text(
                      contactError == null || contactError!.isEmpty
                          ? 'The landlord contact number is not available yet. '
                                'Please try again later.'
                          : 'Could not load landlord contact: $contactError',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
