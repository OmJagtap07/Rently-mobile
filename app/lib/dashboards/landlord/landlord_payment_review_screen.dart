import 'dart:async';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

import '../../design_system/rently_currency.dart';
import '../../services/landlord_payment_review_repository.dart';
import '../../services/security_deposit_repository.dart';

class LandlordPaymentReviewScreen extends StatefulWidget {
  const LandlordPaymentReviewScreen({
    required this.repository,
    required this.securityDepositRepository,
    super.key,
  });

  final LandlordPaymentReviewRepository repository;
  final SecurityDepositRepository securityDepositRepository;

  @override
  State<LandlordPaymentReviewScreen> createState() =>
      _LandlordPaymentReviewScreenState();
}

class _LandlordPaymentReviewScreenState
    extends State<LandlordPaymentReviewScreen> {
  StreamSubscription<List<_ReviewQueueItem>>? _queueSubscription;
  List<_ReviewQueueItem> _items = const [];
  Object? _queueError;
  bool _loading = true;
  bool _listMode = false;
  String? _propertyFilter;
  String? _selectedItemId;
  String? _busyItemId;
  Stream<List<_ReviewQueueItem>>? _queueStream;
  Future<DateTime?>? _lastReviewedAt;
  final Set<String> _dismissedIds = {};
  final Set<String> _deferredIds = {};
  final Map<String, String> _editedUtrs = {};
  final Map<String, int> _reviewedCountByScope = {};
  final Map<String, String> _propertyNames = {};

  @override
  void initState() {
    super.initState();
    _lastReviewedAt = _fetchLastReviewedAt();
    _listenToQueue();
  }

  @override
  void didUpdateWidget(covariant LandlordPaymentReviewScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository ||
        oldWidget.securityDepositRepository !=
            widget.securityDepositRepository) {
      _listenToQueue();
    }
  }

  @override
  void dispose() {
    unawaited(_queueSubscription?.cancel());
    super.dispose();
  }

  Future<DateTime?> _fetchLastReviewedAt() async {
    final results = await Future.wait([
      widget.repository.fetchLastReviewedAt(),
      widget.securityDepositRepository.fetchLastReviewedAt(),
    ]);
    final times = results.whereType<DateTime>().toList()..sort();
    return times.isEmpty ? null : times.last;
  }

  Stream<List<_ReviewQueueItem>> _watchQueue() {
    final controller = StreamController<List<_ReviewQueueItem>>();
    List<LandlordPaymentReview>? rentPayments;
    List<SecurityDepositAttempt>? depositAttempts;
    late StreamSubscription<List<LandlordPaymentReview>> rentSubscription;
    late StreamSubscription<List<SecurityDepositAttempt>> depositSubscription;

    void publish() {
      if (controller.isClosed ||
          rentPayments == null ||
          depositAttempts == null) {
        return;
      }
      controller.add([
        ...rentPayments!.map(_ReviewQueueItem.forRent),
        ...depositAttempts!.map(_ReviewQueueItem.forDeposit),
      ]);
    }

    controller.onListen = () {
      rentSubscription = widget.repository.watchPendingPayments().listen((
        payments,
      ) {
        rentPayments = payments;
        publish();
      }, onError: controller.addError);
      depositSubscription = widget.securityDepositRepository
          .watchPendingLandlordAttempts()
          .listen((attempts) {
            depositAttempts = attempts;
            publish();
          }, onError: controller.addError);
    };
    controller.onCancel = () async {
      await Future.wait([
        rentSubscription.cancel(),
        depositSubscription.cancel(),
      ]);
    };
    return controller.stream;
  }

  void _listenToQueue() {
    unawaited(_queueSubscription?.cancel());
    _queueStream = _watchQueue();
    setState(() {
      _loading = true;
      _queueError = null;
    });
    _queueSubscription = _queueStream!.listen(
      (items) {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _queueError = null;
          _items = items;
          for (final item in items) {
            _propertyNames[item.propertyId] = item.propertyName;
          }
          final available = _orderedItems;
          if (_selectedItemId == null ||
              !available.any((item) => item.id == _selectedItemId)) {
            _selectedItemId = _firstReadyItem?.id;
          }
          _dismissedIds.removeWhere(
            (id) => !items.any((item) => item.id == id),
          );
        });
      },
      onError: (Object error) {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _queueError = error;
        });
      },
    );
  }

  void _refreshQueue() {
    _lastReviewedAt = _fetchLastReviewedAt();
    _listenToQueue();
  }

  List<_ReviewQueueItem> get _filteredItems => _items
      .where(
        (item) => _propertyFilter == null || item.propertyId == _propertyFilter,
      )
      .where((item) => !_dismissedIds.contains(item.id))
      .toList();

  List<_ReviewQueueItem> get _orderedItems {
    final items = _filteredItems;
    items.sort((left, right) {
      final deferredOrder = (_deferredIds.contains(left.id) ? 1 : 0).compareTo(
        _deferredIds.contains(right.id) ? 1 : 0,
      );
      if (deferredOrder != 0) return deferredOrder;
      final submittedOrder = left.submittedAt.compareTo(right.submittedAt);
      return submittedOrder != 0 ? submittedOrder : left.id.compareTo(right.id);
    });
    return items;
  }

  _ReviewQueueItem? get _firstReadyItem {
    for (final item in _orderedItems) {
      if (!_deferredIds.contains(item.id)) return item;
    }
    return null;
  }

  _ReviewQueueItem? get _selectedItem {
    for (final item in _orderedItems) {
      if (item.id == _selectedItemId) return item;
    }
    return null;
  }

  String get _scopeKey => _propertyFilter ?? '*';

  int get _completedInScope => _reviewedCountByScope[_scopeKey] ?? 0;

  void _skipForNow(_ReviewQueueItem item) {
    setState(() {
      _deferredIds.add(item.id);
      _selectedItemId = _firstReadyItem?.id;
    });
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text('Payment moved to the back of the queue.'),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            setState(() {
              _deferredIds.remove(item.id);
              _selectedItemId = item.id;
            });
          },
        ),
      ),
    );
  }

  Future<_ReviewRejection?> _showRejectionDialog() {
    final formKey = GlobalKey<FormState>();
    var reason = _ReviewRejection.options.first;
    var note = '';
    return showDialog<_ReviewRejection>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Reject payment proof'),
          content: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: reason.code,
                  decoration: const InputDecoration(labelText: 'Reason'),
                  items: _ReviewRejection.options
                      .map(
                        (option) => DropdownMenuItem(
                          value: option.code,
                          child: Text(option.label),
                        ),
                      )
                      .toList(),
                  onChanged: (value) {
                    if (value == null) return;
                    setDialogState(() {
                      reason = _ReviewRejection.options.firstWhere(
                        (option) => option.code == value,
                      );
                    });
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  maxLength: 450,
                  maxLines: 3,
                  onChanged: (value) => note = value,
                  decoration: const InputDecoration(
                    labelText: 'Optional note',
                    hintText: 'Add details for the tenant',
                  ),
                  validator: (value) => (value?.length ?? 0) > 450
                      ? 'Keep the note under 450 characters.'
                      : null,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('confirm-payment-rejection'),
              onPressed: () {
                if (!formKey.currentState!.validate()) return;
                Navigator.pop(
                  dialogContext,
                  reason.copyWith(note: note.trim()),
                );
              },
              child: const Text('Reject proof'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _review(
    _ReviewQueueItem item, {
    required String decision,
    _ReviewRejection? rejection,
  }) async {
    if (_busyItemId != null) return;
    setState(() => _busyItemId = item.id);
    final transactionRef = _editedUtrs[item.id]?.trim() ?? item.transactionRef;
    try {
      final String reviewActionId;
      if (item.rentPayment != null) {
        final payment = item.rentPayment!;
        final result = await widget.repository.decidePayment(
          VerifyUpiPaymentRequest(
            paymentId: payment.paymentId,
            decision: decision,
            transactionRef: transactionRef,
            rejectionReasonCode: rejection?.rentReasonCode,
            rejectionExplanation: rejection?.note,
          ),
        );
        reviewActionId = result.reviewActionId;
      } else {
        final attempt = item.depositAttempt!;
        final rejectionText = rejection == null
            ? null
            : '${rejection.label}'
                  '${rejection.note.isEmpty ? '' : ': ${rejection.note}'}';
        final result = await widget.securityDepositRepository.review(
          attemptId: attempt.id,
          decision: decision,
          rejectionReason: rejectionText,
          transactionRef: transactionRef,
        );
        reviewActionId = result.reviewActionId;
      }
      if (!mounted) return;
      setState(() {
        _busyItemId = null;
        _dismissedIds.add(item.id);
        _deferredIds.remove(item.id);
        _reviewedCountByScope['*'] = (_reviewedCountByScope['*'] ?? 0) + 1;
        _reviewedCountByScope[item.propertyId] =
            (_reviewedCountByScope[item.propertyId] ?? 0) + 1;
        _selectedItemId = _firstReadyItem?.id;
        _lastReviewedAt = _fetchLastReviewedAt();
      });
      _showDecisionSnack(item, decision, reviewActionId);
    } catch (error) {
      if (!mounted) return;
      setState(() => _busyItemId = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_actionableError(error)),
          action: SnackBarAction(label: 'Refresh', onPressed: _refreshQueue),
        ),
      );
    }
  }

  void _showDecisionSnack(
    _ReviewQueueItem item,
    String decision,
    String reviewActionId,
  ) {
    final message = decision == 'accept'
        ? 'Payment confirmed received.'
        : 'Payment proof rejected.';
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 9),
        content: Text(message),
        action: reviewActionId.isEmpty
            ? null
            : SnackBarAction(
                label: 'Undo',
                onPressed: () => unawaited(_undoReview(item, reviewActionId)),
              ),
      ),
    );
  }

  Future<void> _undoReview(_ReviewQueueItem item, String reviewActionId) async {
    try {
      if (item.rentPayment != null) {
        await widget.repository.undoDecision(
          paymentId: item.rentPayment!.paymentId,
          reviewActionId: reviewActionId,
        );
      } else {
        await widget.securityDepositRepository.undoReview(
          attemptId: item.depositAttempt!.id,
          reviewActionId: reviewActionId,
        );
      }
      if (!mounted) return;
      setState(() {
        _dismissedIds.remove(item.id);
        _deferredIds.remove(item.id);
        _selectedItemId = item.id;
        _lastReviewedAt = _fetchLastReviewedAt();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Review undone. The payment is back in the queue.'),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Could not undo this review: ${_actionableError(error)}',
          ),
        ),
      );
    }
  }

  Future<void> _reject(_ReviewQueueItem item) async {
    final rejection = await _showRejectionDialog();
    if (rejection == null || !mounted) return;
    await _review(item, decision: 'reject', rejection: rejection);
  }

  void _showProof(_ReviewQueueItem item) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        child: InteractiveViewer(
          minScale: 0.5,
          maxScale: 4,
          child: Image.network(
            item.proofUrl,
            fit: BoxFit.contain,
            errorBuilder: (context, error, stackTrace) => const Padding(
              padding: EdgeInsets.all(24),
              child: Text('Proof image could not be loaded.'),
            ),
          ),
        ),
      ),
    );
  }

  String _actionableError(Object error) {
    if (error is FirebaseFunctionsException) {
      return switch (error.code) {
        'permission-denied' =>
          'Only the owning landlord can review this payment.',
        'failed-precondition' || 'not-found' => 'This payment changed or is no longer awaiting review. Refresh the queue.',
        'already-exists' => 'That UTR is already claimed by another payment. Check the number and try again.',
        'unavailable' || 'deadline-exceeded' =>
          'The result may be uncertain. Refresh the queue before retrying.',
        'unauthenticated' =>
          'Your session expired. Sign in again before reviewing payments.',
        'invalid-argument' =>
          'The decision details were rejected. Check them and retry.',
        _ => 'Could not update the payment. Refresh the queue and try again.',
      };
    }
    if (error is FirebaseException) {
      return switch (error.code) {
        'permission-denied' =>
          'Only the owning landlord can view these payments.',
        'unavailable' || 'deadline-exceeded' =>
          'Connection failed. Check your internet connection and refresh.',
        'unauthenticated' =>
          'Your session expired. Sign in again before reviewing payments.',
        _ =>
          'Could not load the payment queue. Check your connection and retry.',
      };
    }
    if (error is StateError || error is FormatException) {
      return error.toString().replaceFirst('Bad state: ', '');
    }
    return 'Could not update the payment. Refresh the queue and try again.';
  }

  String _submittedLabel(DateTime date) {
    final local = date.toLocal();
    return '${_dateLabel(local)} at '
        '${local.hour.toString().padLeft(2, '0')}:'
        '${local.minute.toString().padLeft(2, '0')}';
  }

  String _dateLabel(DateTime date) =>
      '${date.day.toString().padLeft(2, '0')} '
      '${_monthNames[date.month - 1]} ${date.year}';

  Widget _buildHeader() {
    final properties = Map<String, String>.of(_propertyNames);
    for (final item in _items) {
      properties[item.propertyId] = item.propertyName;
    }
    final propertyIds = properties.keys.toList()
      ..sort((left, right) => properties[left]!.compareTo(properties[right]!));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Payment review queue',
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            IconButton(
              key: const Key('refresh-payment-queue-button'),
              tooltip: 'Refresh review queue',
              onPressed: _refreshQueue,
              icon: const Icon(Icons.refresh),
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints.tightFor(width: 40, height: 40),
              padding: EdgeInsets.zero,
            ),
            TextButton.icon(
              key: const Key('payment-review-list-toggle'),
              onPressed: () => setState(() => _listMode = !_listMode),
              icon: Icon(_listMode ? Icons.view_agenda_outlined : Icons.list),
              label: Text(_listMode ? 'Card view' : 'List view'),
              style: TextButton.styleFrom(
                backgroundColor: Theme.of(context)
                    .colorScheme
                    .surfaceContainerLow,
                shape: const StadiumBorder(),
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 40),
              ),
            ),
          ],
        ),
        Container(
          margin: const EdgeInsets.only(top: 6),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            border: Border.all(
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              Icon(
                Icons.apartment_outlined,
                size: 20,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: DropdownButton<String?>(
                  key: const Key('payment-review-property-filter'),
                  value: _propertyFilter,
                  isExpanded: true,
                  underline: const SizedBox.shrink(),
                  hint: const Text('All properties'),
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('All properties'),
                    ),
                    for (final propertyId in propertyIds)
                      DropdownMenuItem<String?>(
                        value: propertyId,
                        child: Text(
                          properties[propertyId]!,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (value) => setState(() {
                    _propertyFilter = value;
                    _selectedItemId = null;
                  }),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
      ],
    );
  }

  Widget _buildListView(List<_ReviewQueueItem> items) {
    if (items.isEmpty) return _buildCaughtUp();
    return ListView.separated(
      key: const Key('pending-payment-list'),
      itemCount: items.length,
      separatorBuilder: (context, index) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final item = items[index];
        final deferred = _deferredIds.contains(item.id);
        return Card(
          child: ListTile(
            key: Key('payment-review-list-item-${item.id}'),
            leading: CircleAvatar(
              child: Icon(
                item.isDeposit ? Icons.savings_outlined : Icons.receipt_long,
              ),
            ),
            title: Text(item.tenantName),
            subtitle: Text(
              '${item.propertyName} · ${item.unitLabel}\n'
              '${item.billLabel} · '
              '${formatIndianRupeesFromPaise(item.amountClaimedPaise)}'
              '${deferred ? ' · Skipped' : ''}',
            ),
            isThreeLine: true,
            trailing: const Icon(Icons.chevron_right),
            onTap: _busyItemId == null
                ? () => setState(() {
                    _deferredIds.remove(item.id);
                    _selectedItemId = item.id;
                    _listMode = false;
                  })
                : null,
          ),
        );
      },
    );
  }

  Widget _buildCaughtUp() {
    return FutureBuilder<DateTime?>(
      future: _lastReviewedAt,
      builder: (context, snapshot) {
        final lastReviewed = snapshot.data;
        return Center(
          child: Card(
            margin: const EdgeInsets.symmetric(vertical: 16),
            child: SizedBox(
              width: double.infinity,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 36,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 76,
                      height: 76,
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.secondaryContainer,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.task_alt,
                        size: 42,
                        color: Theme.of(context).colorScheme.secondary,
                      ),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      'All caught up',
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 8),
                    if (snapshot.hasError)
                      Text(_actionableError(snapshot.error!))
                    else if (snapshot.connectionState ==
                        ConnectionState.waiting)
                      const Text('Checking your latest review…')
                    else
                      Text(
                        lastReviewed == null
                            ? 'No previous review recorded.'
                            : 'Last review: ${_submittedLabel(lastReviewed)}',
                        textAlign: TextAlign.center,
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildDeferredEmpty() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.snooze, size: 44),
          const SizedBox(height: 12),
          Text(
            'You skipped the remaining payments.',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          TextButton(
            onPressed: () => setState(() {
              _deferredIds.clear();
              _selectedItemId = _firstReadyItem?.id;
            }),
            child: const Text('Review skipped payments'),
          ),
        ],
      ),
    );
  }

  Widget _buildProgress(List<_ReviewQueueItem> items, _ReviewQueueItem item) {
    final completed = _completedInScope;
    final index = items.indexWhere((candidate) => candidate.id == item.id);
    final position = completed + (index < 0 ? 1 : index + 1);
    final total = completed + items.length;
    return Row(
      children: [
        Expanded(
          child: Text(
            '$position of $total in queue',
            style: Theme.of(context).textTheme.titleSmall,
          ),
        ),
        TextButton.icon(
          onPressed: _busyItemId == null ? () => _skipForNow(item) : null,
          icon: const Icon(Icons.skip_next),
          label: const Text('Skip for now'),
        ),
      ],
    );
  }

  Widget _buildPaymentCard(_ReviewQueueItem item) {
    final busy = _busyItemId != null;
    final utrControllerValue = _editedUtrs[item.id] ?? item.transactionRef;
    final warningColor = Theme.of(context).colorScheme.error;
    return Card(
      key: Key('payment-review-card-${item.id}'),
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    item.tenantName,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                Chip(
                  label: Text(item.isDeposit ? 'Deposit' : 'Rent'),
                  avatar: Icon(
                    item.isDeposit
                        ? Icons.savings_outlined
                        : Icons.receipt_long,
                    size: 18,
                  ),
                ),
              ],
            ),
            Text('${item.propertyName} · ${item.unitLabel}'),
            const SizedBox(height: 12),
            Text(
              item.billLabel,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(
              'Amount due: '
              '${formatIndianRupeesFromPaise(item.amountDuePaise)}',
            ),
            Text(
              'Amount claimed: '
              '${formatIndianRupeesFromPaise(item.amountClaimedPaise)}',
            ),
            Text('Payment date: ${item.paymentDate}'),
            Text('Submitted: ${_submittedLabel(item.submittedAt)}'),
            Text('Attempt ${item.attemptNumber}'),
            const SizedBox(height: 8),
            TextFormField(
              key: Key('payment-review-utr-${item.id}'),
              initialValue: utrControllerValue,
              keyboardType: TextInputType.number,
              maxLength: 12,
              decoration: const InputDecoration(
                labelText: 'UTR / reference number',
                helperText: 'Correct the UTR if the screenshot shows a different number.',
              ),
              onChanged: (value) => _editedUtrs[item.id] = value.trim(),
            ),
            if (item.note?.isNotEmpty == true)
              Text('Tenant note: ${item.note}'),
            if (item.amountMismatch)
              _warning(
                'Screenshot amount '
                '${formatIndianRupeesFromPaise(item.screenshotAmountPaise!)}'
                ' does not match the amount due.',
                warningColor,
                Key('payment-amount-warning-${item.id}'),
              ),
            if (item.duplicateUtrDetected)
              _warning(
                'This UTR was already used on another payment.',
                warningColor,
                Key('payment-duplicate-utr-warning-${item.id}'),
              ),
            if (item.submittedAfterDueDate)
              _warning(
                'Submitted after the rent due date (${item.dueDate}).',
                Colors.deepOrange,
                Key('payment-late-warning-${item.id}'),
              ),
            const SizedBox(height: 10),
            Semantics(
              button: true,
              label: 'View payment proof',
              child: InkWell(
                key: Key('payment-proof-image-${item.id}'),
                onTap: () => _showProof(item),
                child: Center(
                  child: Image.network(
                    item.proofUrl,
                    height: 190,
                    width: double.infinity,
                    fit: BoxFit.contain,
                    errorBuilder: (context, error, stackTrace) =>
                        const SizedBox(
                          height: 190,
                          child: Center(
                            child: Text('Proof image could not be loaded.'),
                          ),
                        ),
                  ),
                ),
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => _showProof(item),
                icon: const Icon(Icons.open_in_full),
                label: const Text('Tap proof to zoom'),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              alignment: WrapAlignment.end,
              children: [
                OutlinedButton.icon(
                  key: Key('reject-payment-${item.id}'),
                  onPressed: busy ? null : () => _reject(item),
                  icon: const Icon(Icons.close),
                  label: const Text('Reject'),
                ),
                FilledButton.icon(
                  key: Key('accept-payment-${item.id}'),
                  onPressed: busy
                      ? null
                      : () => _review(item, decision: 'accept'),
                  icon: _busyItemId == item.id
                      ? const SizedBox(
                          height: 16,
                          width: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.check),
                  label: const Text('Confirm received'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _warning(String message, Color color, Key key) => Padding(
    key: key,
    padding: const EdgeInsets.only(top: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.warning_amber_rounded, color: color, size: 18),
        const SizedBox(width: 6),
        Expanded(
          child: Text(message, style: TextStyle(color: color)),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final items = _orderedItems;
    final selected = _selectedItem;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildHeader(),
          if (_loading && _items.isEmpty)
            const Expanded(child: Center(child: CircularProgressIndicator()))
          else if (_queueError != null)
            Expanded(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_actionableError(_queueError!)),
                    const SizedBox(height: 8),
                    TextButton.icon(
                      onPressed: _refreshQueue,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Refresh queue'),
                    ),
                  ],
                ),
              ),
            )
          else if (_listMode)
            Expanded(child: _buildListView(items))
          else if (items.isEmpty)
            Expanded(child: _buildCaughtUp())
          else if (_firstReadyItem == null)
            Expanded(child: _buildDeferredEmpty())
          else
            Expanded(
              child: ListView(
                key: const Key('single-payment-review'),
                padding: const EdgeInsets.only(bottom: 24),
                children: [
                  _buildProgress(items, selected ?? _firstReadyItem!),
                  _buildPaymentCard(selected ?? _firstReadyItem!),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _ReviewQueueItem {
  const _ReviewQueueItem._({
    required this.id,
    required this.propertyId,
    required this.propertyName,
    required this.tenantName,
    required this.unitLabel,
    required this.billLabel,
    required this.amountDuePaise,
    required this.amountClaimedPaise,
    required this.attemptNumber,
    required this.transactionRef,
    required this.paymentDate,
    required this.submittedAt,
    required this.proofUrl,
    required this.isDeposit,
    this.note,
    this.screenshotAmountPaise,
    this.amountMismatch = false,
    this.duplicateUtrDetected = false,
    this.submittedAfterDueDate = false,
    this.dueDate,
    this.rentPayment,
    this.depositAttempt,
  });

  factory _ReviewQueueItem.forRent(LandlordPaymentReview payment) =>
      _ReviewQueueItem._(
        id: 'rent:${payment.paymentId}',
        propertyId: payment.propertyId,
        propertyName: payment.propertyName,
        tenantName: payment.tenantName,
        unitLabel: payment.roomNumber,
        billLabel: 'Rent ${_formatMonth(payment.billingMonth)}',
        amountDuePaise: payment.amountDuePaise,
        amountClaimedPaise: payment.amountClaimedPaise,
        attemptNumber: payment.attemptNumber,
        transactionRef: payment.transactionRef,
        paymentDate: payment.paymentDate,
        submittedAt: payment.submittedAt,
        proofUrl: payment.proofUrl,
        isDeposit: false,
        note: payment.note,
        screenshotAmountPaise: payment.screenshotAmountPaise,
        amountMismatch: payment.amountMismatch,
        duplicateUtrDetected: payment.duplicateUtrDetected,
        submittedAfterDueDate: payment.submittedAfterDueDate,
        dueDate: payment.dueDate,
        rentPayment: payment,
      );

  factory _ReviewQueueItem.forDeposit(SecurityDepositAttempt attempt) =>
      _ReviewQueueItem._(
        id: 'deposit:${attempt.id}',
        propertyId: attempt.propertyId,
        propertyName: attempt.propertyName,
        tenantName: attempt.tenantName.isEmpty
            ? 'Tenant ${attempt.tenantId}'
            : attempt.tenantName,
        unitLabel: attempt.roomNumber.isEmpty
            ? 'Unit ${attempt.unitId}'
            : 'Room ${attempt.roomNumber}',
        billLabel: 'Security deposit',
        amountDuePaise: attempt.amountDuePaise ?? attempt.amountPaise,
        amountClaimedPaise: attempt.amountPaise,
        attemptNumber: attempt.attemptNumber,
        transactionRef: attempt.transactionRef,
        paymentDate: attempt.paymentDate,
        submittedAt: attempt.submittedAt,
        proofUrl: attempt.proofUrl,
        isDeposit: true,
        note: attempt.note,
        screenshotAmountPaise: attempt.screenshotAmountPaise,
        amountMismatch: attempt.amountMismatch,
        duplicateUtrDetected: attempt.duplicateUtrDetected,
        depositAttempt: attempt,
      );

  final String id;
  final String propertyId;
  final String propertyName;
  final String tenantName;
  final String unitLabel;
  final String billLabel;
  final int amountDuePaise;
  final int amountClaimedPaise;
  final int attemptNumber;
  final String transactionRef;
  final String paymentDate;
  final DateTime submittedAt;
  final String proofUrl;
  final bool isDeposit;
  final String? note;
  final int? screenshotAmountPaise;
  final bool amountMismatch;
  final bool duplicateUtrDetected;
  final bool submittedAfterDueDate;
  final String? dueDate;
  final LandlordPaymentReview? rentPayment;
  final SecurityDepositAttempt? depositAttempt;
}

class _ReviewRejection {
  const _ReviewRejection({
    required this.code,
    required this.label,
    required this.rentReasonCode,
    this.note = '',
  });

  final String code;
  final String label;
  final String rentReasonCode;
  final String note;

  _ReviewRejection copyWith({String? note}) => _ReviewRejection(
    code: code,
    label: label,
    rentReasonCode: rentReasonCode,
    note: note ?? this.note,
  );

  static const options = [
    _ReviewRejection(
      code: 'wrong_amount',
      label: 'Wrong amount',
      rentReasonCode: 'incomplete_amount',
    ),
    _ReviewRejection(
      code: 'utr_not_found',
      label: 'UTR not found',
      rentReasonCode: 'incorrect_utr',
    ),
    _ReviewRejection(
      code: 'screenshot_unclear',
      label: 'Screenshot unclear',
      rentReasonCode: 'blurry_or_unreadable_screenshot',
    ),
    _ReviewRejection(
      code: 'wrong_bill',
      label: "Doesn't match this bill",
      rentReasonCode: 'screenshot_bill_mismatch',
    ),
    _ReviewRejection(code: 'other', label: 'Other', rentReasonCode: 'other'),
  ];
}

const _monthNames = [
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

String _formatMonth(String month) {
  final parts = month.split('-');
  final number = parts.length == 2 ? int.tryParse(parts.last) : null;
  if (parts.length != 2 || number == null || number < 1 || number > 12) {
    return month;
  }
  return '${_monthNames[number - 1]} ${parts.first}';
}
