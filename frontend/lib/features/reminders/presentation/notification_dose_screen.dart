import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/feedback_widgets.dart';
import '../../home/data/dose_event.dart';
import '../../home/data/dose_event_repository_exception.dart';
import '../../home/data/dose_event_providers.dart';
import '../../home/providers.dart';
import '../../medications/data/management_refresh.dart';
import '../../medications/data/stock_repository_exception.dart';
import '../providers.dart';
import '../data/profile_time.dart';

class NotificationDoseScreen extends ConsumerStatefulWidget {
  const NotificationDoseScreen({required this.eventId, super.key});

  final int eventId;

  @override
  ConsumerState<NotificationDoseScreen> createState() =>
      _NotificationDoseScreenState();
}

class _NotificationDoseScreenState
    extends ConsumerState<NotificationDoseScreen> {
  bool _updating = false;

  @override
  Widget build(BuildContext context) {
    final event = ref.watch(doseEventProvider(widget.eventId));
    return Scaffold(
      appBar: AppBar(title: const Text('Dose reminder')),
      body: event.when(
        loading: () => const LoadingView(label: 'Loading dose status'),
        error: (error, _) => ErrorView(
          message: error is DoseEventRepositoryException
              ? error.message
              : 'This local dose record could not be loaded.',
          onRetry: () => ref.invalidate(doseEventProvider(widget.eventId)),
        ),
        data: (dose) => _DoseDetails(
          event: dose,
          updating: _updating,
          onChangeStatus: (status) => _changeStatus(dose, status),
        ),
      ),
    );
  }

  Future<void> _changeStatus(DoseEvent event, String status) async {
    final affectsStock = status == 'taken' || event.status == 'taken';
    if (affectsStock) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            status == event.status
                ? 'Retry inventory update?'
                : 'Change dose to ${_capitalize(status)}?',
          ),
          content: const Text(
            'The dose record reflects what you report. Inventory is updated '
            'separately; dose history stays available.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Confirm'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }

    setState(() => _updating = true);
    try {
      final updated = await ref
          .read(doseEventRepositoryProvider)
          .updateStatus(event.id, status);
      if (!mounted) return;
      ref.invalidate(doseEventProvider(event.id));
      refreshLocalMedicationViews(ref, medicationId: updated.medicationId);
      await ref
          .read(reminderNotificationControllerProvider.notifier)
          .onLocalDataChanged();
      if (mounted) {
        _showMessage(
          updated.inventoryIssueMessage ??
              'Dose updated to ${_capitalize(updated.status)}',
        );
      }
    } on DoseEventRepositoryException catch (error) {
      if (mounted) _showMessage(error.message);
    } on StockRepositoryException catch (error) {
      if (mounted) _showMessage(error.message);
    } catch (_) {
      if (mounted) _showMessage('Could not update the dose event.');
    } finally {
      if (mounted) setState(() => _updating = false);
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
}

class _DoseDetails extends StatelessWidget {
  const _DoseDetails({
    required this.event,
    required this.updating,
    required this.onChangeStatus,
  });

  final DoseEvent event;
  final bool updating;
  final ValueChanged<String> onChangeStatus;

  @override
  Widget build(BuildContext context) {
    final scheduledAt = dateTimeInTimezone(event.scheduledAt, event.timezone);
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  event.medicationName,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 12),
                Text(
                  '${event.quantity} ${event.unit} · '
                  '${_formatDate(scheduledAt)} ${event.scheduledTime} '
                  '${event.timezone}',
                ),
                const SizedBox(height: 8),
                Text(
                  event.isOverdue && event.status == 'scheduled'
                      ? 'Current local status: Overdue — not confirmed as taken or missed.'
                      : 'Current local status: ${_capitalize(event.status)}',
                ),
                if (event.inventoryIssueMessage case final message?) ...[
                  const SizedBox(height: 8),
                  Text(
                    message,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          'An overdue dose remains unconfirmed until you record what happened. '
          'Scheduled time alone does not mean a dose was taken.',
        ),
        const SizedBox(height: 20),
        if (event.status == 'cancelled')
          const Text(
            'This dose was cancelled after its schedule changed. Historical '
            'dose records are preserved.',
          )
        else if (updating)
          const Center(child: CircularProgressIndicator())
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (status, label) in const [
                ('taken', 'Mark as taken'),
                ('skipped', 'Mark as skipped'),
                ('missed', 'Mark as missed'),
                ('scheduled', 'Reset to scheduled'),
              ])
                OutlinedButton(
                  onPressed: event.status == status
                      ? null
                      : () => onChangeStatus(status),
                  child: Text(label),
                ),
              if (event.inventoryIssueCode != null && event.status == 'taken')
                OutlinedButton(
                  key: const Key('retry-dose-inventory-update'),
                  onPressed: () => onChangeStatus('taken'),
                  child: const Text('Retry stock update'),
                ),
            ],
          ),
      ],
    );
  }
}

String _capitalize(String value) =>
    value.isEmpty ? value : '${value[0].toUpperCase()}${value.substring(1)}';

String _formatDate(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-'
    '${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';
