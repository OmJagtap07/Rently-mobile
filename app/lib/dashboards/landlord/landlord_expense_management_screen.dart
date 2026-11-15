import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';

import '../../services/landlord_expense_repository.dart';
import '../../services/monthly_billing_repository.dart';

const _allExpenseFilter = '__all__';

class LandlordExpenseManagementScreen extends StatefulWidget {
  LandlordExpenseManagementScreen({
    super.key,
    this.initialPropertyId,
    LandlordExpenseRepository? repository,
  }) : repository = repository ?? FirebaseLandlordExpenseRepository();

  final String? initialPropertyId;
  final LandlordExpenseRepository repository;

  @override
  State<LandlordExpenseManagementScreen> createState() =>
      _LandlordExpenseManagementScreenState();
}

class _LandlordExpenseManagementScreenState
    extends State<LandlordExpenseManagementScreen> {
  late Stream<List<ExpenseProperty>> _properties;
  String? _selectedPropertyId;

  @override
  void initState() {
    super.initState();
    _properties = widget.repository.watchProperties();
    _selectedPropertyId = widget.initialPropertyId;
  }

  @override
  void didUpdateWidget(covariant LandlordExpenseManagementScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.repository, widget.repository)) {
      _properties = widget.repository.watchProperties();
    }
  }

  void _retryProperties() {
    setState(() => _properties = widget.repository.watchProperties());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Expense Management')),
      body: StreamBuilder<List<ExpenseProperty>>(
        stream: _properties,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return _ExpenseErrorState(
              message: _expenseErrorMessage(snapshot.error!),
              onRetry: _retryProperties,
            );
          }
          if (snapshot.connectionState == ConnectionState.waiting &&
              !snapshot.hasData) {
            return const Center(
              child: CircularProgressIndicator(
                key: Key('landlord-expense-properties-loading'),
              ),
            );
          }

          final properties = snapshot.data ?? const <ExpenseProperty>[];
          if (properties.isEmpty) {
            return const Center(
              child: Text(
                'No landlord-owned properties are available.',
                key: Key('landlord-expense-no-properties'),
                textAlign: TextAlign.center,
              ),
            );
          }

          final selectedProperty = properties.firstWhere(
            (property) => property.id == _selectedPropertyId,
            orElse: () => properties.first,
          );
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: DropdownButtonFormField<String>(
                  key: const Key('landlord-expense-property-filter'),
                  isExpanded: true,
                  initialValue: selectedProperty.id,
                  decoration: const InputDecoration(
                    labelText: 'Property',
                    border: OutlineInputBorder(),
                  ),
                  items: properties
                      .map(
                        (property) => DropdownMenuItem(
                          value: property.id,
                          child: Text(
                            property.name,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (value) {
                    if (value == null) return;
                    setState(() => _selectedPropertyId = value);
                  },
                ),
              ),
              Expanded(
                child: _PropertyExpenseList(
                  key: ValueKey(selectedProperty.id),
                  property: selectedProperty,
                  repository: widget.repository,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _PropertyExpenseList extends StatefulWidget {
  const _PropertyExpenseList({
    required this.property,
    required this.repository,
    super.key,
  });

  final ExpenseProperty property;
  final LandlordExpenseRepository repository;

  @override
  State<_PropertyExpenseList> createState() => _PropertyExpenseListState();
}

class _PropertyExpenseListState extends State<_PropertyExpenseList> {
  late Stream<List<LandlordExpense>> _expenses;
  String _categoryFilter = _allExpenseFilter;
  String _statusFilter = _allExpenseFilter;

  @override
  void initState() {
    super.initState();
    _expenses = widget.repository.watchExpenses(widget.property.id);
  }

  void _refreshExpenses() {
    if (!mounted) return;
    setState(() {
      _expenses = widget.repository.watchExpenses(widget.property.id);
    });
  }

  Future<void> _openEditor({LandlordExpense? expense}) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => _ExpenseEditorDialog(
        expense: expense,
        onSave: (submission) async {
          if (expense == null) {
            await widget.repository.createExpense(
              propertyId: widget.property.id,
              category: submission.category,
              description: submission.description,
              amountPaise: submission.amountPaise,
              date: submission.date,
            );
          } else {
            await widget.repository.correctExpense(
              expense: expense,
              changes: submission.changes,
              reason: submission.reason!,
            );
          }
        },
      ),
    );
    if (saved != true || !mounted) return;
    _refreshExpenses();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          expense == null ? 'Expense created.' : 'Expense corrected.',
        ),
      ),
    );
  }

  Future<void> _changeArchiveStatus(LandlordExpense expense) async {
    final isArchived = expense.status == 'archived';
    final action = isArchived ? 'unarchive' : 'archive';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('${isArchived ? 'Unarchive' : 'Archive'} expense?'),
        content: Text(
          isArchived
              ? 'This expense will become active again.'
              : 'This expense will be archived but remain in its history.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            key: const Key('confirm-expense-status'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text('Confirm $action'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      if (isArchived) {
        await widget.repository.unarchiveExpense(expense);
      } else {
        await widget.repository.archiveExpense(expense);
      }
      if (!mounted) return;
      _refreshExpenses();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Expense ${isArchived ? 'unarchived' : 'archived'}.'),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(_expenseErrorMessage(error))));
    }
  }

  Future<void> _showAuditHistory(LandlordExpense expense) {
    return showDialog<void>(
      context: context,
      builder: (context) =>
          _ExpenseAuditDialog(expense: expense, repository: widget.repository),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<LandlordExpense>>(
      stream: _expenses,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _ExpenseErrorState(
            message: _expenseErrorMessage(snapshot.error!),
            onRetry: _refreshExpenses,
          );
        }
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const Center(
            child: CircularProgressIndicator(
              key: Key('landlord-expense-loading'),
            ),
          );
        }

        final expenses = snapshot.data ?? const <LandlordExpense>[];
        final categories = expenses.map((expense) => expense.category).toSet()
          ..removeWhere((category) => category.isEmpty);
        final sortedCategories = categories.toList()..sort();
        final validCategory = categories.contains(_categoryFilter)
            ? _categoryFilter
            : _allExpenseFilter;
        final filtered = expenses
            .where((expense) {
              return (_statusFilter == _allExpenseFilter ||
                      expense.status == _statusFilter) &&
                  (validCategory == _allExpenseFilter ||
                      expense.category == validCategory);
            })
            .toList(growable: false);

        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  SizedBox(
                    width: 160,
                    child: DropdownButtonFormField<String>(
                      key: const Key('landlord-expense-status-filter'),
                      isExpanded: true,
                      initialValue: _statusFilter,
                      decoration: const InputDecoration(labelText: 'Status'),
                      items: const [
                        DropdownMenuItem(
                          value: _allExpenseFilter,
                          child: Text('All statuses'),
                        ),
                        DropdownMenuItem(
                          value: 'active',
                          child: Text('Active'),
                        ),
                        DropdownMenuItem(
                          value: 'archived',
                          child: Text('Archived'),
                        ),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          setState(() => _statusFilter = value);
                        }
                      },
                    ),
                  ),
                  SizedBox(
                    width: 180,
                    child: DropdownButtonFormField<String>(
                      key: const Key('landlord-expense-category-filter'),
                      isExpanded: true,
                      initialValue: validCategory,
                      decoration: const InputDecoration(labelText: 'Category'),
                      items: [
                        const DropdownMenuItem(
                          value: _allExpenseFilter,
                          child: Text('All categories'),
                        ),
                        ...sortedCategories.map(
                          (category) => DropdownMenuItem(
                            value: category,
                            child: Text(
                              category,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          setState(() => _categoryFilter = value);
                        }
                      },
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  key: const Key('create-expense'),
                  onPressed: () => _openEditor(),
                  icon: const Icon(Icons.add),
                  label: const Text('Create expense'),
                ),
              ),
            ),
            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Text(
                        expenses.isEmpty
                            ? 'No expenses for ${widget.property.name}.'
                            : 'No expenses match these filters.',
                        key: const Key('landlord-expense-empty'),
                        textAlign: TextAlign.center,
                      ),
                    )
                  : ListView.builder(
                      key: const Key('landlord-expense-list'),
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                      itemCount: filtered.length,
                      itemBuilder: (context, index) {
                        final expense = filtered[index];
                        return _ExpenseCard(
                          expense: expense,
                          onEdit: () => _openEditor(expense: expense),
                          onToggleArchive: () => _changeArchiveStatus(expense),
                          onAuditHistory: () => _showAuditHistory(expense),
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _ExpenseCard extends StatelessWidget {
  const _ExpenseCard({
    required this.expense,
    required this.onEdit,
    required this.onToggleArchive,
    required this.onAuditHistory,
  });

  final LandlordExpense expense;
  final VoidCallback onEdit;
  final VoidCallback onToggleArchive;
  final VoidCallback onAuditHistory;

  @override
  Widget build(BuildContext context) {
    final isArchived = expense.status == 'archived';
    return Card(
      key: Key('expense-card-${expense.id}'),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    expense.category,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                Chip(
                  key: Key('expense-status-${expense.id}'),
                  label: Text(isArchived ? 'Archived' : 'Active'),
                  visualDensity: VisualDensity.compact,
                  backgroundColor: isArchived
                      ? Colors.grey.shade200
                      : Colors.green.shade100,
                ),
              ],
            ),
            if (expense.description != null) ...[
              const SizedBox(height: 4),
              Text(expense.description!),
            ],
            const SizedBox(height: 8),
            Text('Amount: ${formatPaise(expense.amountPaise)}'),
            Text('Expense date: ${expense.date}'),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                TextButton(
                  key: Key('expense-edit-${expense.id}'),
                  onPressed: onEdit,
                  child: const Text('Correct'),
                ),
                TextButton(
                  key: Key('expense-history-${expense.id}'),
                  onPressed: onAuditHistory,
                  child: const Text('Audit history'),
                ),
                TextButton(
                  key: Key('expense-archive-${expense.id}'),
                  onPressed: onToggleArchive,
                  child: Text(isArchived ? 'Unarchive' : 'Archive'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ExpenseEditorSubmission {
  const _ExpenseEditorSubmission({
    required this.category,
    required this.description,
    required this.amountPaise,
    required this.date,
    required this.changes,
    this.reason,
  });

  final String category;
  final String? description;
  final int amountPaise;
  final String date;
  final Map<String, dynamic> changes;
  final String? reason;
}

typedef _ExpenseEditorSubmit = Future<void> Function(
  _ExpenseEditorSubmission submission,
);

class _ExpenseEditorDialog extends StatefulWidget {
  const _ExpenseEditorDialog({required this.onSave, this.expense});

  final LandlordExpense? expense;
  final _ExpenseEditorSubmit onSave;

  @override
  State<_ExpenseEditorDialog> createState() => _ExpenseEditorDialogState();
}

class _ExpenseEditorDialogState extends State<_ExpenseEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _categoryController;
  late final TextEditingController _descriptionController;
  late final TextEditingController _amountController;
  late final TextEditingController _dateController;
  late final TextEditingController _reasonController;
  bool _isSaving = false;
  String? _errorText;

  bool get _isEditing => widget.expense != null;

  @override
  void initState() {
    super.initState();
    final expense = widget.expense;
    final now = DateTime.now();
    _categoryController = TextEditingController(text: expense?.category ?? '');
    _descriptionController = TextEditingController(
      text: expense?.description ?? '',
    );
    _amountController = TextEditingController(
      text: expense == null
          ? ''
          : formatExpenseAmountInput(expense.amountPaise),
    );
    _dateController = TextEditingController(
      text:
          expense?.date ??
          '${now.year.toString().padLeft(4, '0')}-'
              '${now.month.toString().padLeft(2, '0')}-'
              '${now.day.toString().padLeft(2, '0')}',
    );
    _reasonController = TextEditingController();
  }

  @override
  void dispose() {
    _categoryController.dispose();
    _descriptionController.dispose();
    _amountController.dispose();
    _dateController.dispose();
    _reasonController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final category = _categoryController.text.trim();
    final description = _descriptionController.text.trim();
    final amountPaise = parseExpenseAmountToPaise(_amountController.text)!;
    final date = _dateController.text.trim();
    final reason = _reasonController.text.trim();
    final changes = <String, dynamic>{};
    final expense = widget.expense;

    if (expense != null) {
      if (category != expense.category) changes['category'] = category;
      if (description != (expense.description ?? '')) {
        changes['description'] = description.isEmpty ? null : description;
      }
      if (amountPaise != expense.amountPaise) {
        changes['amount'] = amountPaise;
      }
      if (date != expense.date) changes['date'] = date;
      if (changes.isEmpty) {
        setState(() => _errorText = 'Change at least one expense field.');
        return;
      }
    }

    setState(() {
      _isSaving = true;
      _errorText = null;
    });
    try {
      await widget.onSave(
        _ExpenseEditorSubmission(
          category: category,
          description: description.isEmpty ? null : description,
          amountPaise: amountPaise,
          date: date,
          changes: changes,
          reason: _isEditing ? reason : null,
        ),
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _errorText = _expenseErrorMessage(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(_isEditing ? 'Correct expense' : 'Create expense'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  key: const Key('expense-category-field'),
                  controller: _categoryController,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(labelText: 'Category'),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Enter a category.'
                      : null,
                ),
                TextFormField(
                  key: const Key('expense-description-field'),
                  controller: _descriptionController,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Description (optional)',
                  ),
                ),
                TextFormField(
                  key: const Key('expense-amount-field'),
                  controller: _amountController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Amount (₹)',
                    hintText: 'e.g. 1250.50',
                  ),
                  validator: (value) =>
                      parseExpenseAmountToPaise(value ?? '') == null
                      ? 'Enter a valid amount with at most two decimals.'
                      : null,
                ),
                TextFormField(
                  key: const Key('expense-date-field'),
                  controller: _dateController,
                  keyboardType: TextInputType.datetime,
                  decoration: const InputDecoration(
                    labelText: 'Expense date',
                    hintText: 'YYYY-MM-DD',
                  ),
                  validator: (value) =>
                      !isValidExpenseDateInput(value?.trim() ?? '')
                      ? 'Enter a valid date in YYYY-MM-DD format.'
                      : null,
                ),
                if (_isEditing)
                  TextFormField(
                    key: const Key('expense-correction-reason-field'),
                    controller: _reasonController,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: 'Correction reason',
                    ),
                    validator: (value) => value == null || value.trim().isEmpty
                        ? 'Enter a correction reason.'
                        : null,
                  ),
                if (_errorText != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _errorText!,
                    key: const Key('expense-editor-error'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSaving ? null : () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('save-expense'),
          onPressed: _isSaving ? null : _save,
          child: _isSaving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(_isEditing ? 'Save correction' : 'Create'),
        ),
      ],
    );
  }
}

class _ExpenseAuditDialog extends StatefulWidget {
  const _ExpenseAuditDialog({required this.expense, required this.repository});

  final LandlordExpense expense;
  final LandlordExpenseRepository repository;

  @override
  State<_ExpenseAuditDialog> createState() => _ExpenseAuditDialogState();
}

class _ExpenseAuditDialogState extends State<_ExpenseAuditDialog> {
  late Future<List<ExpenseAuditEvent>> _history;

  @override
  void initState() {
    super.initState();
    _history = widget.repository.getAuditHistory(widget.expense);
  }

  void _retry() {
    setState(() {
      _history = widget.repository.getAuditHistory(widget.expense);
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Expense audit history'),
      content: SizedBox(
        width: 520,
        height: 420,
        child: FutureBuilder<List<ExpenseAuditEvent>>(
          future: _history,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    _expenseErrorMessage(snapshot.error!),
                    textAlign: TextAlign.center,
                  ),
                  TextButton(
                    key: const Key('retry-expense-audit-history'),
                    onPressed: _retry,
                    child: const Text('Retry'),
                  ),
                ],
              );
            }
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(
                child: CircularProgressIndicator(
                  key: Key('expense-audit-history-loading'),
                ),
              );
            }
            final events = snapshot.data ?? const <ExpenseAuditEvent>[];
            if (events.isEmpty) {
              return const Center(
                child: Text('No audit events are available.'),
              );
            }
            return ListView.builder(
              key: const Key('expense-audit-history-list'),
              itemCount: events.length,
              itemBuilder: (context, index) =>
                  _ExpenseAuditEventTile(event: events[index]),
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

class _ExpenseAuditEventTile extends StatelessWidget {
  const _ExpenseAuditEventTile({required this.event});

  final ExpenseAuditEvent event;

  String _timestampLabel(DateTime value) {
    final utc = value.toUtc().toIso8601String();
    return '${utc.substring(0, 10)} ${utc.substring(11, 16)} UTC';
  }

  @override
  Widget build(BuildContext context) {
    return ExpansionTile(
      key: Key('expense-audit-event-${event.id}'),
      title: Text('${_eventLabel(event.eventType)} · v${event.version}'),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Actor: ${event.actorId}'),
          Text('Recorded: ${_timestampLabel(event.createdAt)}'),
          if (event.reason != null) Text('Reason: ${event.reason}'),
        ],
      ),
      children: [
        if (event.before != null)
          _ExpenseAuditSnapshot(label: 'Before', snapshot: event.before!),
        _ExpenseAuditSnapshot(label: 'After', snapshot: event.after),
      ],
    );
  }
}

class _ExpenseAuditSnapshot extends StatelessWidget {
  const _ExpenseAuditSnapshot({required this.label, required this.snapshot});

  final String label;
  final Map<String, dynamic> snapshot;

  @override
  Widget build(BuildContext context) {
    const fields = [
      'propertyId',
      'landlordId',
      'category',
      'description',
      'amount',
      'date',
      'status',
      'createdAt',
      'updatedAt',
      'version',
    ];
    final lines = fields
        .where(snapshot.containsKey)
        .map((field) {
          final rawValue = snapshot[field];
          final value = switch (rawValue) {
            int amount when field == 'amount' => formatPaise(amount),
            Timestamp timestamp => _auditTimestamp(timestamp.toDate()),
            DateTime timestamp => _auditTimestamp(timestamp),
            null => '—',
            _ => rawValue.toString(),
          };
          return '$field: $value';
        })
        .toList(growable: false);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.titleSmall),
          for (final line in lines) Text(line),
        ],
      ),
    );
  }
}

class _ExpenseErrorState extends StatelessWidget {
  const _ExpenseErrorState({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              message,
              key: const Key('landlord-expense-error'),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              key: const Key('retry-landlord-expenses'),
              onPressed: onRetry,
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}

String _auditTimestamp(DateTime value) {
  final utc = value.toUtc().toIso8601String();
  return '${utc.substring(0, 10)} ${utc.substring(11, 16)} UTC';
}

String _eventLabel(String eventType) => switch (eventType) {
  'creation' => 'Created',
  'correction' => 'Corrected',
  'archive' => 'Archived',
  'unarchive' => 'Unarchived',
  _ => eventType,
};

String _expenseErrorMessage(Object error) {
  if (error is FirebaseFunctionsException) {
    return switch (error.code) {
      'failed-precondition' =>
        'This expense changed or its status is no longer valid. '
            'Close this form and reopen the expense before retrying.',
      'already-exists' => 'This operation conflicts with an existing request. Refresh before retrying.',
      'permission-denied' => 'You are not authorized to manage this expense.',
      'unauthenticated' => 'Your session expired. Sign in again.',
      'invalid-argument' =>
        'The expense details were rejected. Check and retry.',
      'not-found' => 'This expense or property is no longer available.',
      _ => 'The expense operation failed. Please retry.',
    };
  }
  if (error is FirebaseException) {
    return switch (error.code) {
      'permission-denied' =>
        'Only the owning landlord can view these expenses.',
      'unauthenticated' => 'Your session expired. Sign in again.',
      'unavailable' => 'Connection failed. Check your internet and retry.',
      _ => 'Could not load expenses. Please retry.',
    };
  }
  if (error is StateError || error is FormatException) {
    return error.toString().replaceFirst('Bad state: ', '');
  }
  return 'Could not complete the expense operation. Please retry.';
}
