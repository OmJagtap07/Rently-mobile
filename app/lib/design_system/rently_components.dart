import 'package:flutter/material.dart';

import 'rently_theme.dart';

class RentlyCard extends StatelessWidget {
  const RentlyCard({
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.all(RentlySpacing.lg),
    this.color,
    super.key,
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final content = Padding(padding: padding, child: child);
    return Card(
      color: color,
      clipBehavior: Clip.antiAlias,
      child: onTap == null ? content : InkWell(onTap: onTap, child: content),
    );
  }
}

class RentlyPrimaryButton extends StatelessWidget {
  const RentlyPrimaryButton({
    required this.label,
    required this.onPressed,
    this.icon,
    this.isLoading = false,
    super.key,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    final child = isLoading
        ? const SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Text(label);
    if (icon == null || isLoading) {
      return FilledButton(onPressed: onPressed, child: child);
    }
    return FilledButton.icon(
      onPressed: onPressed,
      icon: Icon(icon),
      label: child,
    );
  }
}

class RentlyInput extends StatelessWidget {
  const RentlyInput({
    required this.label,
    this.controller,
    this.hint,
    this.prefixIcon,
    this.suffixIcon,
    this.keyboardType,
    this.textInputAction,
    this.obscureText = false,
    this.validator,
    this.onChanged,
    super.key,
  });

  final String label;
  final TextEditingController? controller;
  final String? hint;
  final IconData? prefixIcon;
  final Widget? suffixIcon;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final bool obscureText;
  final FormFieldValidator<String>? validator;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      keyboardType: keyboardType,
      textInputAction: textInputAction,
      obscureText: obscureText,
      validator: validator,
      onChanged: onChanged,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        prefixIcon: prefixIcon == null ? null : Icon(prefixIcon),
        suffixIcon: suffixIcon,
      ),
    );
  }
}

class RentlyStatusBadge extends StatelessWidget {
  const RentlyStatusBadge({required this.status, this.label, super.key});

  final String status;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final (background, foreground) = switch (status) {
      'verified' ||
      'active' ||
      'paid' => (colors.primaryContainer, colors.onPrimaryContainer),
      'rejected' ||
      'overdue' ||
      'failed' => (colors.errorContainer, colors.error),
      'pending_verification' ||
      'due' ||
      'draft' => (colors.secondaryContainer, colors.onSecondaryContainer),
      _ => (colors.surfaceContainerHighest, colors.onSurfaceVariant),
    };
    final text = label ?? status.replaceAll('_', ' ');

    return Semantics(
      label: 'Status: $text',
      child: Container(
        constraints: const BoxConstraints(minHeight: 32),
        padding: const EdgeInsets.symmetric(
          horizontal: RentlySpacing.md,
          vertical: RentlySpacing.xs,
        ),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(RentlyRadii.sm),
        ),
        alignment: Alignment.center,
        child: Text(
          text,
          style: Theme.of(context).textTheme.labelSmall
              ?.copyWith(color: foreground, letterSpacing: 0),
        ),
      ),
    );
  }
}

class RentlySectionHeader extends StatelessWidget {
  const RentlySectionHeader({required this.title, this.trailing, super.key});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(title, style: Theme.of(context).textTheme.titleLarge),
        ),
        trailing ?? const SizedBox.shrink(),
      ],
    );
  }
}

class RentlyLoadingState extends StatelessWidget {
  const RentlyLoadingState({this.message = 'Loading', super.key});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Semantics(
        label: message,
        liveRegion: true,
        child: Padding(
          padding: const EdgeInsets.all(RentlySpacing.xxl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: RentlySpacing.lg),
              Text(message, style: Theme.of(context).textTheme.bodyMedium),
            ],
          ),
        ),
      ),
    );
  }
}

class RentlyMetricSkeleton extends StatelessWidget {
  const RentlyMetricSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.surfaceContainerHighest;
    return Semantics(
      label: 'Loading financial summary',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 108,
            height: 14,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(RentlyRadii.sm),
            ),
          ),
          const SizedBox(height: RentlySpacing.md),
          Container(
            width: 144,
            height: 26,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(RentlyRadii.sm),
            ),
          ),
        ],
      ),
    );
  }
}

class RentlyEmptyState extends StatelessWidget {
  const RentlyEmptyState({
    required this.title,
    required this.message,
    this.icon = Icons.inbox_outlined,
    this.action,
    super.key,
  });

  final String title;
  final String message;
  final IconData icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(RentlySpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: colors.onSurfaceVariant),
            const SizedBox(height: RentlySpacing.lg),
            Text(
              title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: RentlySpacing.sm),
            Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            if (action != null) ...[
              const SizedBox(height: RentlySpacing.lg),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}

class RentlyErrorState extends StatelessWidget {
  const RentlyErrorState({
    required this.message,
    required this.onRetry,
    this.title = 'Unable to load this information',
    super.key,
  });

  final String title;
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return RentlyEmptyState(
      icon: Icons.cloud_off_outlined,
      title: title,
      message: message,
      action: RentlyPrimaryButton(
        label: 'Try again',
        icon: Icons.refresh,
        onPressed: onRetry,
      ),
    );
  }
}
