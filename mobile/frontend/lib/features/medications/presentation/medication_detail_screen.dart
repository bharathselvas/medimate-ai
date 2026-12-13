import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/widgets/feedback_widgets.dart';
import '../../home/providers.dart';
import '../../home/data/dose_event.dart';
import '../../reminders/data/profile_time.dart';
import '../../reminders/providers.dart';
import '../data/management_refresh.dart';
import '../data/medication.dart';
import '../data/medication_management_models.dart';
import '../data/medication_repository_exception.dart';
import '../data/stock_repository_exception.dart';
import '../providers.dart';
import '../data/schedule_repository_exception.dart';

class MedicationDetailScreen extends ConsumerWidget {
  const MedicationDetailScreen({required this.medicationId, super.key});

  final int medicationId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final details = ref.watch(medicationDetailsProvider(medicationId));
    return Scaffold(
      appBar: AppBar(
        title: const Text('Medicine details'),
        actions: [
          details.maybeWhen(
            data: (value) => IconButton(
              tooltip: 'Edit medicine',
              onPressed: () => context.push(
                '/medicines/$medicationId/edit',
                extra: value.medication,
              ),
              icon: const Icon(Icons.edit_outlined),
            ),
            orElse: () => const SizedBox.shrink(),
          ),
        ],
      ),
      body: details.when(
        loading: () => const LoadingView(label: 'Loading medicine details'),
        error: (error, _) => ErrorView(
          message: error is MedicationRepositoryException
              ? error.message
              : error is AppException
              ? error.message
              : 'Could not load medicine details.',
          onRetry: () =>
              ref.invalidate(medicationDetailsProvider(medicationId)),
        ),
        data: (value) => _MedicationDetailsContent(details: value),
      ),
    );
  }
}

class _MedicationDetailsContent extends ConsumerStatefulWidget {
  const _MedicationDetailsContent({required this.details});

  final MedicationDetails details;

  @override
  ConsumerState<_MedicationDetailsContent> createState() =>
      _MedicationDetailsContentState();
}

class _MedicationDetailsContentState
    extends ConsumerState<_MedicationDetailsContent> {
  bool _updatingStatus = false;
  bool _resolvingIdentity = false;
  final Set<int> _updatingScheduleIds = {};

  Medication get _medication => widget.details.medication;
  int get _medicationId => _medication.id;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 900),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 36),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Text(
                              _medication.name,
                              style: Theme.of(context).textTheme.headlineSmall,
                            ),
                          ),
                          StatusPill(
                            label: _statusLabel(_medication.status),
                            color: _medication.status == 'active'
                                ? colors.primary
                                : colors.onSurfaceVariant,
                          ),
                        ],
                      ),
                      if (_medication.genericName case final generic?)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(generic),
                        ),
                      const SizedBox(height: 12),
                      Text(
                        'Record changes do not change your clinician’s instructions.',
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: colors.onSurfaceVariant),
                      ),
                      const SizedBox(height: 12),
                      Align(
                        alignment: Alignment.centerRight,
                        child: PopupMenuButton<String>(
                          tooltip: 'Change medication status',
                          enabled: !_updatingStatus,
                          icon: _updatingStatus
                              ? const SizedBox.square(
                                  dimension: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.more_vert),
                          onSelected: _changeStatus,
                          itemBuilder: (context) => [
                            for (final (value, label) in _statuses)
                              PopupMenuItem(
                                value: value,
                                enabled: value != _medication.status,
                                child: Text(label),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              _section(
                context,
                title: 'Medication information',
                child: _medicationInformation(context),
              ),
              _section(
                context,
                title: 'Schedule',
                child: _scheduleSection(context, widget.details.schedules),
              ),
              _section(
                context,
                title: 'Dose history',
                child: _doseHistorySection(context, widget.details.doseEvents),
              ),
              if (widget.details.relatedFeaturesAvailable) ...[
                _section(
                  context,
                  title: 'Identity resolution',
                  child: _identitySection(context, widget.details.identity),
                ),
              ] else
                _section(
                  context,
                  title: 'Identity resolution',
                  child: const _HonestEmptyText(
                    'Identity review results are saved on this device.',
                  ),
                ),
              _section(
                context,
                title: 'Stock and refill',
                child: _stockSection(context, widget.details),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _medicationInformation(BuildContext context) {
    final fields = <(String, String?)>[
      ('Strength', _medication.strength),
      ('Dosage form', _medication.dosageForm),
      (
        'Dose',
        _medication.dosage == null
            ? null
            : '${_medication.dosage} ${_medication.dosageUnit ?? ''}'.trim(),
      ),
      ('Frequency', _medication.frequency),
      ('Route', _medication.route),
      (
        'Start date',
        _medication.startDate == null
            ? null
            : _formatDate(_medication.startDate!),
      ),
      (
        'End date',
        _medication.endDate == null ? null : _formatDate(_medication.endDate!),
      ),
      (
        'Instructions',
        _medication.instructions.trim().isEmpty
            ? null
            : _medication.instructions.trim(),
      ),
    ];
    final present = fields.where((field) => field.$2 != null).toList();
    return Column(
      children: [
        if (present.isEmpty)
          const _HonestEmptyText('No additional medication details recorded.')
        else
          for (final field in present)
            _InfoRow(label: field.$1, value: field.$2!),
        if (_medication.activeIngredients?.isNotEmpty == true) ...[
          const Divider(height: 24),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Recorded active ingredients',
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          const SizedBox(height: 6),
          for (final ingredient in _medication.activeIngredients!)
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text(
                  ingredient['name']?.toString() ??
                      ingredient['canonical_name']?.toString() ??
                      'Ingredient name not recorded',
                ),
              ),
            ),
        ],
      ],
    );
  }

  Widget _identitySection(
    BuildContext context,
    MedicationIdentityResult result,
  ) {
    final identity = result.identity;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            StatusPill(
              label: _identityStatusLabel(result.status),
              color: result.status == 'resolved'
                  ? Theme.of(context).colorScheme.primary
                  : Theme.of(context).colorScheme.tertiary,
            ),
            if (result.providerVersion != null)
              Text('Provider version ${result.providerVersion}'),
          ],
        ),
        const SizedBox(height: 8),
        Text(result.message),
        if (identity != null) ...[
          const SizedBox(height: 10),
          Text(
            identity.canonicalName,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (identity.brandName != null)
            _InfoRow(label: 'Brand', value: identity.brandName!),
          if (identity.genericName != null)
            _InfoRow(label: 'Generic', value: identity.genericName!),
          if (identity.strength != null)
            _InfoRow(label: 'Normalized strength', value: identity.strength!),
          if (identity.dosageForm != null)
            _InfoRow(label: 'Dosage form', value: identity.dosageForm!),
          _InfoRow(
            label: 'Provider identifier',
            value: '${identity.providerKey} ${identity.providerIdentifier}',
          ),
          if (identity.ingredients.isNotEmpty)
            _InfoRow(
              label: 'Verified ingredients',
              value: identity.ingredients
                  .map((item) => item.canonicalName)
                  .join(', '),
            ),
          SelectableText(identity.sourceUrl),
        ],
        if (result.status != 'resolved' && result.candidates.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            'Which one matches your medicine? Tap to choose.',
            style: Theme.of(context).textTheme.titleSmall
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
        ],
        for (final candidate in result.candidates) ...[
          const Divider(height: 1),
          if (result.status == 'resolved')
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    candidate.canonicalName,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  Text(_candidateSubtitle(candidate)),
                ],
              ),
            )
          else
            ListTile(
              key: Key('identity-candidate-${candidate.providerIdentifier}'),
              contentPadding: EdgeInsets.zero,
              enabled: !_resolvingIdentity,
              title: Text(candidate.canonicalName),
              subtitle: Text(_candidateSubtitle(candidate)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _selectCandidate(candidate),
            ),
        ],
        const SizedBox(height: 12),
        Text(
          'Review identity sends the medicine name to RxNorm at the U.S. '
          'National Library of Medicine. Strength, form, and route are used '
          'on-device to filter results. This is terminology lookup, not a '
          'safety check.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _resolvingIdentity ? null : _resolveIdentity,
          icon: _resolvingIdentity
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.manage_search_outlined),
          label: Text(
            _resolvingIdentity ? 'Checking identity' : 'Review identity',
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'The original medicine name is preserved; normalization does not change it.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  Widget _scheduleSection(
    BuildContext context,
    List<MedicationSchedule> schedules,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            key: const Key('add-schedule'),
            onPressed: () => _openScheduleForm(),
            icon: const Icon(Icons.add_alarm_outlined),
            label: const Text('Add schedule'),
          ),
        ),
        if (schedules.isEmpty)
          const _HonestEmptyText(
            'No schedule records are available for this medicine.',
          ),
        for (final schedule in schedules)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.schedule_outlined),
            title: Text(
              '${schedule.doseQuantity} ${schedule.doseUnit} · '
              '${_formatTime(context, schedule.scheduledTime)}',
            ),
            subtitle: Text(
              '${schedule.recurrenceDays.map(_capitalize).join(', ')} · '
              'From ${_formatDate(schedule.startDate)}'
              '${schedule.endDate == null ? '' : ' · Until ${_formatDate(schedule.endDate!)}'}',
            ),
            trailing: Wrap(
              spacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                StatusPill(label: schedule.isActive ? 'Active' : 'Inactive'),
                IconButton(
                  tooltip: 'Edit schedule',
                  onPressed: _updatingScheduleIds.contains(schedule.id)
                      ? null
                      : () => _openScheduleForm(schedule: schedule),
                  icon: const Icon(Icons.edit_outlined),
                ),
                IconButton(
                  tooltip: schedule.isActive
                      ? 'Deactivate schedule'
                      : 'Activate schedule',
                  onPressed: _updatingScheduleIds.contains(schedule.id)
                      ? null
                      : () => _toggleSchedule(schedule),
                  icon: _updatingScheduleIds.contains(schedule.id)
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          schedule.isActive
                              ? Icons.pause_circle_outline
                              : Icons.play_circle_outline,
                        ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _doseHistorySection(BuildContext context, List<DoseEvent> events) {
    return Column(
      children: [
        if (events.isEmpty)
          const _HonestEmptyText(
            'No dose history is available for this medicine.',
          ),
        for (final event in events)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.event_note_outlined),
            title: Text(
              '${_formatDate(dateTimeInTimezone(event.scheduledAt, event.timezone))} · '
              '${event.quantity} ${event.unit}',
            ),
            subtitle: Text(
              'Scheduled ${event.scheduledTime} ${event.timezone}'
              '${event.actualTakenAt == null ? '' : ' · Taken at ${_formatDateTime(event.actualTakenAt!)} device time'}',
            ),
            trailing: StatusPill(label: _capitalize(event.status)),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () =>
                context.push('/medicines/$_medicationId/dose-history'),
            icon: const Icon(Icons.history),
            label: const Text('View and filter history'),
          ),
        ),
      ],
    );
  }

  Future<void> _openScheduleForm({MedicationSchedule? schedule}) async {
    final path = schedule == null
        ? '/medicines/$_medicationId/schedules/new'
        : '/medicines/$_medicationId/schedules/${schedule.id}/edit';
    final saved = await context.push<bool>(path, extra: schedule);
    if (saved == true && mounted) {
      refreshMedicationViews(ref, medicationId: _medicationId);
    }
  }

  Future<void> _toggleSchedule(MedicationSchedule schedule) async {
    final nextState = !schedule.isActive;
    final action = nextState ? 'activate' : 'deactivate';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('${_capitalize(action)} this schedule?'),
        content: const Text(
          'This changes future schedule generation only. Existing dose history will be preserved.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _updatingScheduleIds.add(schedule.id));
    try {
      await ref
          .read(scheduleRepositoryProvider)
          .setActive(schedule.id, nextState);
      if (!mounted) return;
      refreshLocalMedicationViews(ref, medicationId: _medicationId);
      ref
        ..invalidate(todayDosesProvider)
        ..invalidate(homeOverviewProvider);
      await ref
          .read(reminderNotificationControllerProvider.notifier)
          .onLocalDataChanged();
      _showMessage('Schedule ${nextState ? 'activated' : 'deactivated'}');
    } on ScheduleRepositoryException catch (error) {
      if (mounted) _showMessage(error.message);
    } catch (_) {
      if (mounted) _showMessage('Could not update the schedule.');
    } finally {
      if (mounted) {
        setState(() => _updatingScheduleIds.remove(schedule.id));
      }
    }
  }

  Widget _stockSection(BuildContext context, MedicationDetails details) {
    final stock = details.stock;
    final hasInitialStock = details.stockTransactions.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            StatusPill(label: _stockStatusLabel(stock.stockStatus)),
            Text(
              stock.currentQuantity == null
                  ? 'No stock transactions recorded'
                  : '${stock.currentQuantity} ${stock.quantityUnit ?? ''}'
                        .trim(),
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ],
        ),
        if (stock.lowStockThreshold != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Low-stock threshold: ${stock.lowStockThreshold} ${stock.quantityUnit ?? ''}'
                  .trim(),
            ),
          ),
        if (stock.estimatedDaysRemaining != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'Estimated remaining: ${stock.estimatedDaysRemaining} days'
              '${stock.estimatedRunOutDate == null ? '' : ' · expected ${_formatDate(stock.estimatedRunOutDate!)}'}',
            ),
          ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.tonalIcon(
              onPressed: () => _editStock(
                context,
                hasInitialStock ? 'addition' : 'initial_stock',
                stock,
              ),
              icon: const Icon(Icons.add_box_outlined),
              label: Text(
                hasInitialStock ? 'Add stock' : 'Record initial stock',
              ),
            ),
            OutlinedButton.icon(
              onPressed: () => _editStock(context, 'adjustment', stock),
              icon: const Icon(Icons.tune),
              label: const Text('Adjust stock'),
            ),
            TextButton.icon(
              onPressed: () => _editStockSettings(context, stock),
              icon: const Icon(Icons.settings_outlined),
              label: const Text('Stock settings'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          'Transaction history',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        if (details.stockTransactions.isEmpty)
          const _HonestEmptyText('No stock transactions are recorded.')
        else
          for (final transaction in details.stockTransactions.reversed)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.receipt_long_outlined),
              title: Text(_transactionLabel(transaction.transactionType)),
              subtitle: Text(
                [
                  _formatDateTime(transaction.createdAt),
                  if (transaction.reason != null &&
                      transaction.reason!.isNotEmpty)
                    transaction.reason!,
                ].join(' · '),
              ),
              trailing: Text(
                '${transaction.quantity} ${transaction.quantityUnit ?? ''}'
                    .trim(),
              ),
            ),
      ],
    );
  }

  Widget _section(
    BuildContext context, {
    required String title,
    required Widget child,
  }) => Card(
    margin: const EdgeInsets.only(top: 14),
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [SectionHeading(title), const SizedBox(height: 12), child],
      ),
    ),
  );

  Future<void> _changeStatus(String nextStatus) async {
    if (nextStatus == _medication.status) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Change status to ${_statusLabel(nextStatus)}?'),
        content: const Text(
          'Only the medicine status changes. History stays unchanged; follow your clinician’s instructions.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => _updatingStatus = true);
    try {
      await ref
          .read(medicationRepositoryProvider)
          .changeStatus(_medicationId, nextStatus);
      if (!mounted) return;
      refreshLocalMedicationViews(
        ref,
        medicationId: _medicationId,
        refreshSafety: true,
      );
      await ref
          .read(reminderNotificationControllerProvider.notifier)
          .onLocalDataChanged();
      _showMessage('Medicine status updated');
    } on MedicationRepositoryException catch (error) {
      if (mounted) _showMessage(error.message);
    } on AppException catch (error) {
      if (mounted) _showMessage(error.message);
    } catch (_) {
      if (mounted) _showMessage('Could not update medicine status.');
    } finally {
      if (mounted) setState(() => _updatingStatus = false);
    }
  }

  Future<void> _resolveIdentity() async {
    setState(() => _resolvingIdentity = true);
    try {
      final result = await ref
          .read(medicationRelatedRepositoryProvider)
          .resolveIdentity(_medicationId);
      if (!mounted) return;
      ref.invalidate(medicationDetailsProvider(_medicationId));
      refreshLocalMedicationViews(
        ref,
        medicationId: _medicationId,
        refreshSafety: true,
      );
      _showMessage(result.message);
    } on AppException catch (error) {
      if (mounted) _showMessage(error.message);
    } catch (_) {
      if (mounted) _showMessage('Could not review medicine identity.');
    } finally {
      if (mounted) setState(() => _resolvingIdentity = false);
    }
  }

  Future<void> _selectCandidate(MedicationIdentity candidate) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Use this match?'),
        content: Text(
          '${candidate.canonicalName}\n\nWe’ll use its ingredients for '
          'allergy and repeated-ingredient checks. Your medicine name stays '
          'the same.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Use this match'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _resolvingIdentity = true);
    try {
      final result = await ref
          .read(medicationRelatedRepositoryProvider)
          .selectCandidate(_medicationId, candidate);
      if (!mounted) return;
      ref.invalidate(medicationDetailsProvider(_medicationId));
      refreshLocalMedicationViews(
        ref,
        medicationId: _medicationId,
        refreshSafety: true,
      );
      _showMessage(
        result.status == 'resolved'
            ? 'Matched. This medicine is now included in safety checks.'
            : result.message,
      );
    } on AppException catch (error) {
      if (mounted) _showMessage(error.message);
    } catch (_) {
      if (mounted) _showMessage('Could not save this match.');
    } finally {
      if (mounted) setState(() => _resolvingIdentity = false);
    }
  }

  Future<void> _editStock(
    BuildContext context,
    String transactionType,
    MedicationStock stock,
  ) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => _StockTransactionDialog(
        transactionType: transactionType,
        quantityUnit: stock.quantityUnit,
        onSubmit: (input) async {
          await ref
              .read(stockRepositoryProvider)
              .addTransaction(
                _medicationId,
                transactionType: transactionType,
                quantity: input.quantity,
                quantityUnit: input.quantityUnit,
                reason: input.reason,
              );
          if (!mounted) return;
          refreshLocalMedicationViews(ref, medicationId: _medicationId);
          _showMessage('Stock transaction recorded');
        },
      ),
    );
  }

  Future<void> _editStockSettings(
    BuildContext context,
    MedicationStock stock,
  ) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => _StockSettingsDialog(
        quantityUnit: stock.quantityUnit,
        lowStockThreshold: stock.lowStockThreshold,
        onSubmit: (unit, threshold) async {
          await ref
              .read(stockRepositoryProvider)
              .updateSettings(
                _medicationId,
                quantityUnit: unit,
                lowStockThreshold: threshold,
              );
          if (!mounted) return;
          refreshLocalMedicationViews(ref, medicationId: _medicationId);
          _showMessage('Stock settings updated');
        },
      ),
    );
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
}

class _StockInput {
  const _StockInput({
    required this.quantity,
    required this.quantityUnit,
    this.reason,
  });

  final String quantity;
  final String quantityUnit;
  final String? reason;
}

class _StockTransactionDialog extends StatefulWidget {
  const _StockTransactionDialog({
    required this.transactionType,
    required this.quantityUnit,
    required this.onSubmit,
  });

  final String transactionType;
  final String? quantityUnit;
  final Future<void> Function(_StockInput input) onSubmit;

  @override
  State<_StockTransactionDialog> createState() =>
      _StockTransactionDialogState();
}

class _StockTransactionDialogState extends State<_StockTransactionDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _quantityController;
  late final TextEditingController _unitController;
  final _reasonController = TextEditingController();
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _quantityController = TextEditingController();
    _unitController = TextEditingController(text: widget.quantityUnit ?? '');
  }

  @override
  void dispose() {
    _quantityController.dispose();
    _unitController.dispose();
    _reasonController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isAdjustment = widget.transactionType == 'adjustment';
    final title = switch (widget.transactionType) {
      'initial_stock' => 'Record initial stock',
      'addition' => 'Add stock',
      _ => 'Adjust stock',
    };
    return AlertDialog(
      title: Text(title),
      content: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                key: const Key('stock-quantity'),
                controller: _quantityController,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                  signed: true,
                ),
                decoration: InputDecoration(
                  labelText: isAdjustment
                      ? 'Adjustment amount *'
                      : 'Quantity *',
                  helperText: isAdjustment
                      ? 'Use a negative amount to reduce recorded stock.'
                      : null,
                ),
                validator: _validateQuantity,
              ),
              TextFormField(
                key: const Key('stock-unit'),
                controller: _unitController,
                decoration: const InputDecoration(labelText: 'Quantity unit *'),
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'Enter a stock unit'
                    : null,
              ),
              TextFormField(
                controller: _reasonController,
                maxLength: 1000,
                decoration: const InputDecoration(
                  labelText: 'Reason (optional)',
                ),
              ),
              if (_error != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('submit-stock-transaction'),
          onPressed: _saving ? null : _submit,
          child: _saving
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Save'),
        ),
      ],
    );
  }

  String? _validateQuantity(String? value) {
    final input = value?.trim() ?? '';
    final quantity = num.tryParse(input);
    if (quantity == null) return 'Enter a valid quantity';
    if (!RegExp(r'^-?\d{1,9}(\.\d{1,3})?$').hasMatch(input)) {
      return 'Use up to 3 decimal places';
    }
    if (widget.transactionType == 'adjustment') {
      return quantity == 0 ? 'Adjustment cannot be zero' : null;
    }
    return quantity <= 0 ? 'Quantity must be greater than zero' : null;
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSubmit(
        _StockInput(
          quantity: _quantityController.text.trim(),
          quantityUnit: _unitController.text.trim(),
          reason: _reasonController.text.trim().isEmpty
              ? null
              : _reasonController.text.trim(),
        ),
      );
      if (mounted) Navigator.pop(context);
    } on AppException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on StockRepositoryException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not save stock transaction.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }
}

class _StockSettingsDialog extends StatefulWidget {
  const _StockSettingsDialog({
    required this.quantityUnit,
    required this.lowStockThreshold,
    required this.onSubmit,
  });

  final String? quantityUnit;
  final String? lowStockThreshold;
  final Future<void> Function(String unit, String? threshold) onSubmit;

  @override
  State<_StockSettingsDialog> createState() => _StockSettingsDialogState();
}

class _StockSettingsDialogState extends State<_StockSettingsDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _unitController;
  late final TextEditingController _thresholdController;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _unitController = TextEditingController(text: widget.quantityUnit ?? '');
    _thresholdController = TextEditingController(
      text: widget.lowStockThreshold ?? '',
    );
  }

  @override
  void dispose() {
    _unitController.dispose();
    _thresholdController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Stock settings'),
    content: Form(
      key: _formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            key: const Key('stock-settings-unit'),
            controller: _unitController,
            decoration: const InputDecoration(labelText: 'Quantity unit *'),
            validator: (value) => value == null || value.trim().isEmpty
                ? 'Enter a stock unit'
                : null,
          ),
          TextFormField(
            key: const Key('stock-threshold'),
            controller: _thresholdController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'Low-stock threshold (optional)',
            ),
            validator: (value) {
              final input = value?.trim() ?? '';
              if (input.isEmpty) return null;
              final number = num.tryParse(input);
              if (number == null || number < 0) {
                return 'Enter zero or a positive threshold';
              }
              if (!RegExp(r'^\d{1,9}(\.\d{1,3})?$').hasMatch(input)) {
                return 'Use up to 3 decimal places';
              }
              return null;
            },
          ),
          if (_error != null)
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const Key('save-stock-settings'),
        onPressed: _saving ? null : _submit,
        child: _saving
            ? const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Text('Save'),
      ),
    ],
  );

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSubmit(
        _unitController.text.trim(),
        _thresholdController.text.trim().isEmpty
            ? null
            : _thresholdController.text.trim(),
      );
      if (mounted) Navigator.pop(context);
    } on AppException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on StockRepositoryException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not save stock settings.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 120,
          child: Text(
            label,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        Expanded(child: Text(value)),
      ],
    ),
  );
}

class _HonestEmptyText extends StatelessWidget {
  const _HonestEmptyText(this.message);

  final String message;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Text(
      message,
      style: Theme.of(context).textTheme.bodyMedium
          ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );
}

const _statuses = [
  ('active', 'Active'),
  ('paused', 'Paused'),
  ('completed', 'Completed'),
  ('discontinued', 'Discontinued'),
];

String _statusLabel(String status) => switch (status) {
  'active' => 'Active',
  'paused' => 'Paused',
  'completed' => 'Completed',
  'discontinued' => 'Discontinued',
  _ => status,
};

String _identityStatusLabel(String status) => switch (status) {
  'resolved' => 'Resolved',
  'ambiguous' => 'Ambiguous',
  'unresolved' => 'Unresolved',
  'unavailable' => 'Unavailable',
  'not_attempted' => 'Not checked',
  _ => 'Unresolved',
};

String _stockStatusLabel(String status) => switch (status) {
  'sufficient' => 'Sufficient',
  'low' => 'Low stock',
  'out_of_stock' => 'Out of stock',
  _ => 'Unknown',
};

String _transactionLabel(String type) => switch (type) {
  'initial_stock' => 'Initial stock',
  'addition' => 'Stock added',
  'adjustment' => 'Manual adjustment',
  'dose_deduction' => 'Dose deduction',
  'dose_reversal' => 'Dose reversal',
  _ => type,
};

String _capitalize(String value) =>
    value.isEmpty ? value : '${value[0].toUpperCase()}${value.substring(1)}';

String _formatDate(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-'
    '${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';

String _formatDateTime(DateTime value) {
  final local = value.toLocal();
  return '${_formatDate(local)} '
      '${local.hour.toString().padLeft(2, '0')}:'
      '${local.minute.toString().padLeft(2, '0')}';
}

String _formatTime(BuildContext context, String value) {
  final parts = value.split(':');
  if (parts.length < 2) return value;
  final hour = int.tryParse(parts[0]);
  final minute = int.tryParse(parts[1]);
  if (hour == null || minute == null) return value;
  return TimeOfDay(hour: hour, minute: minute).format(context);
}

String _candidateSubtitle(MedicationIdentity candidate) => [
  '${candidate.providerKey} ${candidate.providerIdentifier}',
  if (candidate.strength != null) candidate.strength!,
  if (candidate.dosageForm != null) candidate.dosageForm!,
].join(' · ');
