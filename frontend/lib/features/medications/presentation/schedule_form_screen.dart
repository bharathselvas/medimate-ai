import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/widgets/feedback_widgets.dart';
import '../../home/providers.dart';
import '../../../features/profile/providers.dart';
import '../../reminders/data/profile_time.dart';
import '../../reminders/providers.dart';
import '../data/management_refresh.dart';
import '../data/medication_management_models.dart';
import '../data/schedule_repository_exception.dart';
import '../providers.dart';

class ScheduleFormScreen extends ConsumerStatefulWidget {
  const ScheduleFormScreen({
    required this.medicationId,
    this.schedule,
    super.key,
  });

  final int medicationId;
  final MedicationSchedule? schedule;

  @override
  ConsumerState<ScheduleFormScreen> createState() => _ScheduleFormScreenState();
}

class _ScheduleFormScreenState extends ConsumerState<ScheduleFormScreen> {
  static const _weekdays = [
    ('monday', 'Mon'),
    ('tuesday', 'Tue'),
    ('wednesday', 'Wed'),
    ('thursday', 'Thu'),
    ('friday', 'Fri'),
    ('saturday', 'Sat'),
    ('sunday', 'Sun'),
  ];

  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _quantityController;
  late final TextEditingController _unitController;
  late final Set<String> _selectedDays;
  DateTime? _startDate;
  DateTime? _endDate;
  TimeOfDay? _scheduledTime;
  bool _isActive = true;
  bool _saving = false;

  bool get _isEditing => widget.schedule != null;

  @override
  void initState() {
    super.initState();
    final schedule = widget.schedule;
    _quantityController = TextEditingController(
      text: schedule?.doseQuantity ?? '',
    );
    _unitController = TextEditingController(text: schedule?.doseUnit ?? '');
    _selectedDays = {...?schedule?.recurrenceDays};
    _scheduledTime = schedule == null
        ? null
        : _parseTime(schedule.scheduledTime);
    _startDate = schedule?.startDate;
    _endDate = schedule?.endDate;
    _isActive = schedule?.isActive ?? true;
  }

  @override
  void dispose() {
    _quantityController.dispose();
    _unitController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final timezone = ref.watch(profileTimezoneProvider);
    final medication = ref.watch(medicationProvider(widget.medicationId));
    return Scaffold(
      appBar: AppBar(
        title: Text(_isEditing ? 'Edit schedule' : 'Add schedule'),
      ),
      body: timezone.when(
        loading: () => const LoadingView(label: 'Loading schedule timezone'),
        error: (error, _) => ErrorView(
          message: error.toString(),
          onRetry: () => ref.invalidate(profileTimezoneProvider),
        ),
        data: (timezoneName) => medication.when(
          loading: () => const LoadingView(label: 'Loading medicine'),
          error: (error, _) => ErrorView(
            message: error.toString(),
            onRetry: () =>
                ref.invalidate(medicationProvider(widget.medicationId)),
          ),
          data: (medicine) {
            final today = currentDateInTimezone(timezoneName);
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: Form(
                  key: _formKey,
                  child: ListView(
                    padding: const EdgeInsets.all(20),
                    children: [
                      Text(
                        medicine.name,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Schedule times follow the profile timezone: $timezoneName.',
                      ),
                      if (medicine.status == 'paused')
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            'This medicine is paused. Dose events are generated only while the medicine is active.',
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ),
                      const SizedBox(height: 20),
                      TextFormField(
                        key: const Key('schedule-dose-quantity'),
                        controller: _quantityController,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Dose amount',
                        ),
                        validator: (value) => _validPositiveDecimal(value)
                            ? null
                            : 'Enter a dose amount greater than zero',
                      ),
                      const SizedBox(height: 14),
                      TextFormField(
                        key: const Key('schedule-dose-unit'),
                        controller: _unitController,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: const InputDecoration(
                          labelText: 'Dose unit',
                          hintText: 'For example, tablet or mL',
                        ),
                        validator: (value) =>
                            value == null || value.trim().isEmpty
                            ? 'Enter a dose unit'
                            : null,
                      ),
                      const SizedBox(height: 18),
                      OutlinedButton.icon(
                        key: const Key('schedule-time'),
                        onPressed: _saving ? null : _chooseTime,
                        icon: const Icon(Icons.schedule_outlined),
                        label: Text(
                          _scheduledTime == null
                              ? 'Choose time'
                              : 'Time: ${_formatTime(context, _scheduledTime!)}',
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        'Repeat on',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          for (final (day, label) in _weekdays)
                            FilterChip(
                              key: Key('weekday-$day'),
                              label: Text(label),
                              selected: _selectedDays.contains(day),
                              onSelected: _saving
                                  ? null
                                  : (selected) {
                                      setState(() {
                                        if (selected) {
                                          _selectedDays.add(day);
                                        } else {
                                          _selectedDays.remove(day);
                                        }
                                      });
                                    },
                            ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Start date'),
                        subtitle: Text(_formatDate(_startDate ?? today)),
                        trailing: const Icon(Icons.calendar_today_outlined),
                        onTap: _saving ? null : () => _chooseDate(today),
                      ),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('End date (optional)'),
                        subtitle: Text(
                          _endDate == null
                              ? 'No end date'
                              : _formatDate(_endDate!),
                        ),
                        trailing: Wrap(
                          spacing: 4,
                          children: [
                            if (_endDate != null)
                              IconButton(
                                tooltip: 'Clear end date',
                                onPressed: _saving
                                    ? null
                                    : () => setState(() => _endDate = null),
                                icon: const Icon(Icons.clear),
                              ),
                            IconButton(
                              tooltip: 'Choose end date',
                              onPressed: _saving
                                  ? null
                                  : () => _chooseEndDate(today),
                              icon: const Icon(Icons.calendar_today_outlined),
                            ),
                          ],
                        ),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Schedule active'),
                        value: _isActive,
                        onChanged: _saving
                            ? null
                            : (value) => setState(() => _isActive = value),
                      ),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        key: const Key('save-schedule'),
                        onPressed: _saving
                            ? null
                            : () => _save(today, timezoneName),
                        icon: _saving
                            ? const SizedBox.square(
                                dimension: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.save_outlined),
                        label: Text(
                          _isEditing ? 'Save schedule' : 'Add schedule',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _chooseTime() async {
    final selected = await showTimePicker(
      context: context,
      initialTime: _scheduledTime ?? TimeOfDay.now(),
    );
    if (selected != null && mounted) {
      setState(() => _scheduledTime = selected);
    }
  }

  Future<void> _chooseDate(DateTime initialDate) async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _startDate ?? initialDate,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (selected != null && mounted) {
      setState(() {
        _startDate = _dateOnly(selected);
        if (_endDate != null && _endDate!.isBefore(_startDate!)) {
          _endDate = null;
        }
      });
    }
  }

  Future<void> _chooseEndDate(DateTime initialDate) async {
    final start = _startDate ?? initialDate;
    final selected = await showDatePicker(
      context: context,
      initialDate: _endDate ?? start,
      firstDate: start,
      lastDate: DateTime(2100),
    );
    if (selected != null && mounted) {
      setState(() => _endDate = _dateOnly(selected));
    }
  }

  Future<void> _save(DateTime today, String timezoneName) async {
    if (!_formKey.currentState!.validate()) return;
    if (_scheduledTime == null) {
      _showMessage('Choose a schedule time.');
      return;
    }
    if (_selectedDays.isEmpty) {
      _showMessage('Select at least one weekday.');
      return;
    }
    final startDate = _startDate ?? today;
    if (_endDate != null && _endDate!.isBefore(startDate)) {
      _showMessage('End date cannot be earlier than the start date.');
      return;
    }
    final time = _scheduledTime!;
    final values = <String, dynamic>{
      'scheduled_time':
          '${time.hour.toString().padLeft(2, '0')}:'
          '${time.minute.toString().padLeft(2, '0')}:00',
      'dose_quantity': _quantityController.text.trim(),
      'dose_unit': _unitController.text.trim(),
      'recurrence_days': [
        for (final (day, _) in _weekdays)
          if (_selectedDays.contains(day)) day,
      ],
      'start_date': _formatDate(startDate),
      'end_date': _endDate == null ? null : _formatDate(_endDate!),
    };
    if (!_isEditing) values['is_active'] = _isActive;

    setState(() => _saving = true);
    try {
      final repository = ref.read(scheduleRepositoryProvider);
      if (_isEditing) {
        final schedule = widget.schedule!;
        await repository.update(schedule.id, values);
        if (schedule.isActive != _isActive) {
          await repository.setActive(schedule.id, _isActive);
        }
      } else {
        await repository.create(widget.medicationId, values);
      }
      if (!mounted) return;
      refreshLocalMedicationViews(ref, medicationId: widget.medicationId);
      ref
        ..invalidate(todayDosesProvider)
        ..invalidate(homeOverviewProvider);
      await ref
          .read(reminderNotificationControllerProvider.notifier)
          .onLocalDataChanged();
      if (!mounted) return;
      _showMessage('Schedule ${_isEditing ? 'updated' : 'added'}');
      context.pop(true);
    } on ScheduleRepositoryException catch (error) {
      _showMessage(error.message);
    } catch (_) {
      _showMessage('Could not save the schedule. Please try again.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
}

bool _validPositiveDecimal(String? value) {
  final parsed = double.tryParse(value?.trim() ?? '');
  return parsed != null && parsed.isFinite && parsed > 0;
}

DateTime _dateOnly(DateTime value) =>
    DateTime(value.year, value.month, value.day);

String _formatDate(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-'
    '${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';

TimeOfDay? _parseTime(String value) {
  final parts = value.split(':');
  if (parts.length < 2) return null;
  final hour = int.tryParse(parts[0]);
  final minute = int.tryParse(parts[1]);
  if (hour == null || minute == null) return null;
  return TimeOfDay(hour: hour, minute: minute);
}

String _formatTime(BuildContext context, TimeOfDay value) =>
    value.format(context);
