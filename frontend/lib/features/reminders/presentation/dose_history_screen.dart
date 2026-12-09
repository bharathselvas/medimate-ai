import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/feedback_widgets.dart';
import '../../home/data/dose_event.dart';
import '../../home/providers.dart';
import '../../reminders/data/profile_time.dart';
import '../../profile/providers.dart';

class DoseHistoryScreen extends ConsumerStatefulWidget {
  const DoseHistoryScreen({required this.medicationId, super.key});

  final int medicationId;

  @override
  ConsumerState<DoseHistoryScreen> createState() => _DoseHistoryScreenState();
}

class _DoseHistoryScreenState extends ConsumerState<DoseHistoryScreen> {
  static const _statuses = ['scheduled', 'taken', 'skipped', 'missed'];

  DateTime? _startDate;
  DateTime? _endDate;
  String? _status;

  @override
  Widget build(BuildContext context) {
    final timezone = ref.watch(profileTimezoneProvider);
    final query = DoseHistoryQuery(
      medicationId: widget.medicationId,
      startDate: _startDate,
      endDate: _endDate,
      status: _status,
    );
    final events = ref.watch(doseHistoryProvider(query));
    return Scaffold(
      appBar: AppBar(title: const Text('Dose history')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                timezone.when(
                  loading: () => const LinearProgressIndicator(),
                  error: (error, _) => Text(error.toString()),
                  data: (zone) => Text(
                    'Dates and scheduled times use $zone.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _chooseDateRange,
                      icon: const Icon(Icons.date_range_outlined),
                      label: Text(_dateRangeLabel()),
                    ),
                    if (_startDate != null || _endDate != null)
                      TextButton(
                        onPressed: () => setState(() {
                          _startDate = null;
                          _endDate = null;
                        }),
                        child: const Text('Clear dates'),
                      ),
                  ],
                ),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      ChoiceChip(
                        label: const Text('All statuses'),
                        selected: _status == null,
                        onSelected: (_) => setState(() => _status = null),
                      ),
                      for (final status in _statuses)
                        Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: ChoiceChip(
                            label: Text(_capitalize(status)),
                            selected: _status == status,
                            onSelected: (_) => setState(() => _status = status),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: events.when(
              loading: () => const LoadingView(label: 'Loading dose history'),
              error: (error, _) => ErrorView(
                message: error.toString(),
                onRetry: () => ref.invalidate(doseHistoryProvider(query)),
              ),
              data: (items) {
                if (items.isEmpty) {
                  return const EmptyState(
                    icon: Icons.history,
                    title: 'No dose history found',
                    message: 'No local dose events match the selected filters.',
                  );
                }
                return RefreshIndicator(
                  onRefresh: () async =>
                      ref.invalidate(doseHistoryProvider(query)),
                  child: ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: items.length,
                    separatorBuilder: (context, index) =>
                        const SizedBox(height: 8),
                    itemBuilder: (context, index) =>
                        _HistoryTile(event: items[index]),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _chooseDateRange() async {
    try {
      final timezoneName = await ref.read(profileTimezoneProvider.future);
      if (!mounted) return;
      final selected = await showDateRangePicker(
        context: context,
        firstDate: DateTime(2000),
        lastDate: DateTime(2100),
        initialDateRange: _startDate == null || _endDate == null
            ? null
            : DateTimeRange(start: _startDate!, end: _endDate!),
        currentDate: currentDateInTimezone(timezoneName),
        helpText: 'Filter dose history',
      );
      if (selected != null && mounted) {
        setState(() {
          _startDate = DateTime(
            selected.start.year,
            selected.start.month,
            selected.start.day,
          );
          _endDate = DateTime(
            selected.end.year,
            selected.end.month,
            selected.end.day,
          );
        });
      }
    } catch (_) {
      if (mounted) _showMessage('Could not load the profile timezone.');
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  String _dateRangeLabel() {
    if (_startDate == null && _endDate == null) return 'Filter by date';
    final start = _startDate == null ? 'Any date' : _formatDate(_startDate!);
    final end = _endDate == null ? 'Any date' : _formatDate(_endDate!);
    return '$start – $end';
  }
}

class _HistoryTile extends StatelessWidget {
  const _HistoryTile({required this.event});

  final DoseEvent event;

  @override
  Widget build(BuildContext context) {
    final scheduledAt = dateTimeInTimezone(event.scheduledAt, event.timezone);
    final actualTime = event.actualTakenAt?.toLocal();
    return Card(
      child: ListTile(
        leading: const Icon(Icons.event_note_outlined),
        title: Text('${event.medicationName} · ${_capitalize(event.status)}'),
        subtitle: Text(
          'Scheduled ${_formatDate(scheduledAt)} ${event.scheduledTime} '
          '${event.timezone} · ${event.quantity} ${event.unit}'
          '${actualTime == null ? '' : '\nTaken ${_formatDate(actualTime)} ${_formatTime(actualTime)} device time'}',
        ),
        isThreeLine: actualTime != null,
      ),
    );
  }
}

String _capitalize(String value) =>
    value.isEmpty ? value : '${value[0].toUpperCase()}${value.substring(1)}';

String _formatDate(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-'
    '${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';

String _formatTime(DateTime value) =>
    '${value.hour.toString().padLeft(2, '0')}:'
    '${value.minute.toString().padLeft(2, '0')}';
