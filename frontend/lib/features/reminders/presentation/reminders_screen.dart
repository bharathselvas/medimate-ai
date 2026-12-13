import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/widgets/feedback_widgets.dart';
import '../../home/data/dose_event.dart';
import '../../home/data/dose_event_providers.dart';
import '../../home/providers.dart';
import '../../home/data/dose_event_repository_exception.dart';
import '../../medications/data/schedule_repository_exception.dart';
import '../../profile/providers.dart';
import '../data/profile_time.dart';
import '../providers.dart';

class RemindersScreen extends ConsumerStatefulWidget {
  const RemindersScreen({super.key});

  @override
  ConsumerState<RemindersScreen> createState() => _RemindersScreenState();
}

class _RemindersScreenState extends ConsumerState<RemindersScreen> {
  bool _generating = false;

  @override
  Widget build(BuildContext context) {
    final doses = ref.watch(todayDosesProvider);
    final timezone = ref.watch(profileTimezoneProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Today’s schedule'),
        actions: [
          IconButton(
            tooltip: 'Reminder settings',
            onPressed: () => context.push('/reminder-settings'),
            icon: const Icon(Icons.notifications_outlined),
          ),
          TextButton.icon(
            onPressed: () => context.go('/medicines'),
            icon: const Icon(Icons.medication_outlined),
            label: const Text('Schedules'),
          ),
        ],
      ),
      body: doses.when(
        loading: () => const LoadingView(label: 'Loading today’s schedule'),
        error: (error, _) => ErrorView(
          message: error is Exception
              ? error.toString()
              : 'Could not load local dose records.',
          onRetry: () => ref.invalidate(todayDosesProvider),
        ),
        data: (items) => RefreshIndicator(
          onRefresh: () async {
            ref
              ..invalidate(todayDosesProvider)
              ..invalidate(homeOverviewProvider);
          },
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
            children: [
              timezone.when(
                loading: () => const LinearProgressIndicator(),
                error: (error, _) => Text(error.toString()),
                data: (zone) => Text(
                  'Dose times use $zone.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              const SizedBox(height: 12),
              _DoseCounts(doses: items),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.tonalIcon(
                    key: const Key('generate-today-doses'),
                    onPressed: _generating
                        ? null
                        : () => _generateToday(timezone),
                    icon: _generating
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh),
                    label: Text(
                      _generating ? 'Creating…' : 'Create today’s doses',
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => context.go('/medicines'),
                    icon: const Icon(Icons.edit_calendar_outlined),
                    label: const Text('Manage schedules'),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              if (items.isEmpty)
                const EmptyState(
                  icon: Icons.event_available_outlined,
                  title: 'No dose records today',
                  message: 'Create dose records from your active schedules.',
                )
              else ...[
                Text(
                  'Dose timeline',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 4),
                Text(
                  'Select a dose to record its status.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 10),
                for (final event in items)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _DoseTile(event: event),
                  ),
              ],
              const SizedBox(height: 12),
              TextButton.icon(
                onPressed: () => context.go('/medicines'),
                icon: const Icon(Icons.history),
                label: const Text('Open a medicine to view dose history'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _generateToday(AsyncValue<String> timezone) async {
    final zone = switch (timezone) {
      AsyncData(:final value) => value,
      AsyncError(:final error) => _showProfileError(error),
      _ => null,
    };
    if (zone == null) return;
    setState(() => _generating = true);
    try {
      final date = currentDateInTimezone(zone);
      final result = await ref
          .read(doseEventRepositoryProvider)
          .generateWithConflicts(startDate: date, endDate: date);
      if (!mounted) return;
      ref
        ..invalidate(todayDosesProvider)
        ..invalidate(homeOverviewProvider);
      await ref
          .read(reminderNotificationControllerProvider.notifier)
          .onLocalDataChanged();
      _showMessage(
        '${result.createdCount == 0 ? 'No new dose events. Existing events are unchanged.' : '${result.createdCount} dose '
                  '${result.createdCount == 1 ? 'event was' : 'events were'} created.'}'
        '${result.conflicts.isEmpty ? '' : ' ${result.conflicts.length} occurrence(s) were skipped because the scheduled local time does not exist during a daylight-saving change; no time was shifted.'}',
      );
    } on DoseEventRepositoryException catch (error) {
      _showMessage(error.message);
    } on ScheduleRepositoryException catch (error) {
      _showMessage(error.message);
    } catch (_) {
      _showMessage('Could not generate dose events.');
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  String? _showProfileError(Object error) {
    if (!mounted) return null;
    _showMessage(error.toString());
    return null;
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
}

class _DoseCounts extends StatelessWidget {
  const _DoseCounts({required this.doses});

  final List<DoseEvent> doses;

  @override
  Widget build(BuildContext context) {
    final taken = doses.where((dose) => dose.status == 'taken').length;
    final skipped = doses.where((dose) => dose.status == 'skipped').length;
    final missed = doses.where((dose) => dose.status == 'missed').length;
    final pending = doses.where((dose) => dose.status == 'scheduled').length;
    final overdue = doses.where((dose) => dose.isOverdue).length;
    final resolved = taken + skipped + missed;
    final adherence = resolved == 0 ? null : taken / resolved * 100;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Today’s progress',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 14,
              runSpacing: 8,
              children: [
                _CountLabel('Scheduled', doses.length),
                _CountLabel('Pending', pending),
                _CountLabel('Overdue · unconfirmed', overdue),
                _CountLabel('Taken', taken),
                _CountLabel('Skipped', skipped),
                _CountLabel('Missed', missed),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              adherence == null
                  ? 'Record a dose to see adherence.'
                  : 'Adherence: ${adherence.toStringAsFixed(0)}% '
                        '($taken/$resolved recorded; scheduled doses excluded).',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

class _CountLabel extends StatelessWidget {
  const _CountLabel(this.label, this.count);

  final String label;
  final int count;

  @override
  Widget build(BuildContext context) => Text('$label: $count');
}

class _DoseTile extends StatelessWidget {
  const _DoseTile({required this.event});

  final DoseEvent event;

  @override
  Widget build(BuildContext context) {
    final actualTime = event.actualTakenAt?.toLocal();
    return Card(
      child: ListTile(
        onTap: () => context.push('/local-dose-events/${event.id}'),
        leading: Icon(_statusIcon(event.status)),
        title: Text(event.medicationName),
        subtitle: Text(
          '${_formatTime(context, event.scheduledTime)} · '
          '${event.quantity} ${event.unit} · ${event.timezone}'
          '${event.isOverdue ? '\nOverdue — record what happened' : ''}'
          '${actualTime == null ? '' : '\nTaken ${_formatDateTime(actualTime)} device time'}',
        ),
        isThreeLine: actualTime != null || event.isOverdue,
        trailing: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Chip(
            label: Text(
              event.isOverdue && event.status == 'scheduled'
                  ? 'Overdue'
                  : _capitalize(event.status),
            ),
          ),
        ),
      ),
    );
  }
}

String _capitalize(String value) =>
    value.isEmpty ? value : '${value[0].toUpperCase()}${value.substring(1)}';

IconData _statusIcon(String status) => switch (status) {
  'taken' => Icons.check_circle_outline,
  'skipped' => Icons.remove_circle_outline,
  'missed' => Icons.error_outline,
  _ => Icons.schedule_outlined,
};

String _formatTime(BuildContext context, String value) {
  final parts = value.split(':');
  if (parts.length < 2) return value;
  final hour = int.tryParse(parts[0]);
  final minute = int.tryParse(parts[1]);
  if (hour == null || minute == null) return value;
  return TimeOfDay(hour: hour, minute: minute).format(context);
}

String _formatDateTime(DateTime value) =>
    '${value.year}-${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')} '
    '${value.hour.toString().padLeft(2, '0')}:'
    '${value.minute.toString().padLeft(2, '0')}';
