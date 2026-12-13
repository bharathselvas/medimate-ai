import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/widgets/app_logo.dart';
import '../../../core/widgets/feedback_widgets.dart';
import '../../medications/data/management_refresh.dart';
import '../../medications/data/medication_management_models.dart';
import '../../medications/providers.dart';
import '../../profile/data/profile_models.dart';
import '../../profile/providers.dart';
import '../../reminders/providers.dart';
import '../data/dose_event.dart';
import '../data/dose_event_providers.dart';
import '../providers.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  bool _saving = false;

  @override
  Widget build(BuildContext context) {
    final doses = ref.watch(todayDosesProvider);
    final profile = ref.watch(profileProvider);
    final stock = ref.watch(lowStockProvider);
    final reminders = ref.watch(reminderNotificationControllerProvider);
    final lowStock = stock.asData?.value.isNotEmpty ?? false;

    return Scaffold(
      appBar: AppBar(
        title: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppLogo(),
            SizedBox(width: 10),
            Flexible(child: Text('MediMate')),
          ],
        ),
        actions: [
          IconButton(
            key: const Key('home-view-reminders'),
            tooltip: 'View reminders',
            onPressed: () => context.push('/reminders'),
            icon: const Icon(Icons.notifications_outlined),
          ),
          IconButton(
            tooltip: 'Scan prescription',
            onPressed: () => context.push('/prescriptions/scan'),
            icon: const Icon(Icons.document_scanner_outlined),
          ),
          IconButton(
            key: const Key('home-action-add-medicine'),
            tooltip: 'Add medicine',
            onPressed: () => context.push('/medicines/new'),
            icon: const Icon(Icons.add_circle_outline),
          ),
          IconButton(
            key: const Key('home-settings'),
            tooltip: 'Settings',
            onPressed: () => context.push('/settings'),
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 700),
          child: RefreshIndicator(
            onRefresh: _refresh,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 36),
              children: [
                _Greeting(
                  profile: profile,
                  onRetryProfile: () => ref.invalidate(profileProvider),
                ),
                const SizedBox(height: 16),
                if (reminders.initialized &&
                    !reminders.enabled &&
                    reminders.syncStatus != ReminderSyncStatus.failed) ...[
                  _ReminderPrompt(
                    onEnable: () => ref
                        .read(reminderNotificationControllerProvider.notifier)
                        .enableReminders(),
                  ),
                  const SizedBox(height: 16),
                ],
                const SectionHeading('Today’s schedule'),
                const SizedBox(height: 4),
                _TodaySchedule(
                  doses: doses,
                  saving: _saving,
                  onRetry: () => ref.invalidate(todayDosesProvider),
                  onOpenDose: (dose) =>
                      context.push('/local-dose-events/${dose.id}'),
                  onTake: _take,
                ),
                if (lowStock || stock.hasError) ...[
                  const SizedBox(height: 16),
                  const SectionHeading('Running low'),
                  const SizedBox(height: 8),
                  _LowStockSection(
                    stock: stock,
                    onRetry: () => ref.invalidate(lowStockProvider),
                    onOpenMedicine: (item) =>
                        context.push('/medicines/${item.medicationId}'),
                    onManage: () => context.go('/medicines'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _take(List<DoseEvent> pending) async {
    setState(() => _saving = true);
    try {
      final notices = await _setStatus(pending, 'taken');
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(notices.isEmpty ? 'Marked as taken' : notices.first),
            persist: false,
            action: SnackBarAction(
              label: 'Undo',
              onPressed: () => _setStatus(pending, 'scheduled'),
            ),
          ),
        );
    } on Object {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save. Please try again.')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<List<String>> _setStatus(List<DoseEvent> doses, String status) async {
    final repository = ref.read(doseEventRepositoryProvider);
    final notices = <String>[];
    for (final dose in doses) {
      final updated = await repository.updateStatus(dose.id, status);
      final notice = updated.inventoryIssueMessage;
      if (notice != null) notices.add(notice);
    }
    if (!mounted) return notices;
    refreshLocalMedicationViews(ref);
    await ref
        .read(reminderNotificationControllerProvider.notifier)
        .onLocalDataChanged();
    return notices;
  }

  Future<void> _refresh() async {
    final results = await Future.wait<bool>([
      _refreshRequest(ref.refresh(todayDosesProvider.future)),
      _refreshRequest(ref.refresh(profileProvider.future)),
      _refreshRequest(ref.refresh(lowStockProvider.future)),
    ]);
    if (mounted && results.contains(false)) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Some sections could not refresh. Try again below.'),
          ),
        );
    }
  }

  Future<bool> _refreshRequest<T>(Future<T> request) async {
    try {
      await request;
      return true;
    } on Object {
      return false;
    }
  }
}

class _Greeting extends StatelessWidget {
  const _Greeting({required this.profile, required this.onRetryProfile});

  final AsyncValue<HealthProfile?> profile;
  final VoidCallback onRetryProfile;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = profile.asData?.value?.fullName?.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _todayLabel(),
          style: theme.textTheme.labelLarge?.copyWith(
            color: theme.colorScheme.primary,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '${_greeting()}${name == null || name.isEmpty ? '' : ', $name'}',
          style: theme.textTheme.headlineMedium,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        if (profile.hasError)
          TextButton.icon(
            onPressed: onRetryProfile,
            icon: const Icon(Icons.person_outline),
            label: const Text('Profile unavailable · Retry'),
          ),
      ],
    );
  }
}

class _ReminderPrompt extends StatelessWidget {
  const _ReminderPrompt({required this.onEnable});

  final VoidCallback onEnable;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Reminders are off',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            key: const Key('home-enable-reminders'),
            onPressed: onEnable,
            icon: const Icon(Icons.notifications_active_outlined),
            label: const Text('Turn on reminders'),
          ),
        ],
      ),
    ),
  );
}

class _TodaySchedule extends StatelessWidget {
  const _TodaySchedule({
    required this.doses,
    required this.saving,
    required this.onRetry,
    required this.onOpenDose,
    required this.onTake,
  });

  /// How long before its time a dose group can be confirmed.
  static const _earlyWindow = Duration(hours: 1);

  final AsyncValue<List<DoseEvent>> doses;
  final bool saving;
  final VoidCallback onRetry;
  final ValueChanged<DoseEvent> onOpenDose;
  final ValueChanged<List<DoseEvent>> onTake;

  @override
  Widget build(BuildContext context) => doses.when(
    skipLoadingOnReload: true,
    loading: () => const _LoadingCard(label: 'Loading today’s doses'),
    error: (error, _) => _SectionError(
      message: _errorMessage(error, 'Could not load today’s schedule.'),
      onRetry: onRetry,
    ),
    data: (items) {
      if (items.isEmpty) {
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Row(
              children: [
                Icon(
                  Icons.event_available_outlined,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 12),
                const Expanded(child: Text('No doses scheduled for today.')),
              ],
            ),
          ),
        );
      }
      final groups = <String, List<DoseEvent>>{};
      for (final dose in items) {
        groups.putIfAbsent(dose.scheduledTime, () => []).add(dose);
      }
      final taken = items.where((dose) => dose.status == 'taken').length;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '$taken of ${items.length} taken',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(
            value: taken / items.length,
            minHeight: 10,
            borderRadius: BorderRadius.circular(5),
          ),
          for (final entry in groups.entries) ...[
            const SizedBox(height: 16),
            _group(context, entry.key, entry.value),
          ],
        ],
      );
    },
  );

  Widget _group(BuildContext context, String time, List<DoseEvent> items) {
    final theme = Theme.of(context);
    final pending = items.where((dose) => dose.status == 'scheduled').toList();
    final due =
        pending.isNotEmpty &&
        !pending.first.scheduledAt
            .subtract(_earlyWindow)
            .isAfter(DateTime.now());
    return Card(
      key: Key('home-group-$time'),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text(
              '${_partOfDay(time)} · ${_timeLabel(context, time)}',
              style: theme.textTheme.headlineSmall,
            ),
          ),
          for (final dose in items) _DoseTile(dose: dose, onTap: onOpenDose),
          if (due)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: FilledButton.icon(
                key: Key('home-take-$time'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(64),
                  textStyle: theme.textTheme.titleLarge,
                ),
                onPressed: saving ? null : () => onTake(pending),
                icon: const Icon(Icons.check, size: 28),
                label: Text(
                  pending.length == 1 ? 'I took it' : 'I took them all',
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _DoseTile extends StatelessWidget {
  const _DoseTile({required this.dose, required this.onTap});

  final DoseEvent dose;
  final ValueChanged<DoseEvent> onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final actualTime = dose.actualTakenAt?.toLocal();
    return ListTile(
      key: Key('home-dose-${dose.id}'),
      onTap: () => onTap(dose),
      leading: Icon(
        _statusIcon(dose.status),
        size: 32,
        color: _statusColor(context, dose.status),
      ),
      title: Text(
        dose.medicationName,
        style: theme.textTheme.titleLarge,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        '${dose.quantity} ${dose.unit}'
        '${actualTime == null ? '' : '\nTaken at ${_clockTime(context, actualTime)}'}',
        style: theme.textTheme.titleMedium,
      ),
      // A pending dose needs no label; the clock icon says enough.
      trailing: dose.status == 'scheduled'
          ? null
          : StatusPill(
              label: _statusLabel(dose.status),
              icon: _statusIcon(dose.status),
              color: _statusColor(context, dose.status),
            ),
    );
  }
}

class _LowStockSection extends StatelessWidget {
  const _LowStockSection({
    required this.stock,
    required this.onRetry,
    required this.onOpenMedicine,
    required this.onManage,
  });

  final AsyncValue<List<MedicationStock>> stock;
  final VoidCallback onRetry;
  final ValueChanged<MedicationStock> onOpenMedicine;
  final VoidCallback onManage;

  @override
  Widget build(BuildContext context) => stock.when(
    loading: () => const _LoadingCard(label: 'Loading stock alerts'),
    error: (error, _) => _SectionError(
      message: _errorMessage(error, 'Stock alerts are unavailable.'),
      onRetry: onRetry,
    ),
    data: (items) {
      if (items.isEmpty) return const SizedBox.shrink();
      final visible = items.take(4).toList();
      return Card(
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            for (final item in visible)
              ListTile(
                key: Key('home-stock-${item.medicationId}'),
                onTap: () => onOpenMedicine(item),
                leading: Icon(
                  item.stockStatus == 'out_of_stock'
                      ? Icons.error_outline
                      : Icons.inventory_2_outlined,
                  color: item.stockStatus == 'out_of_stock'
                      ? Theme.of(context).colorScheme.error
                      : Theme.of(context).colorScheme.tertiary,
                ),
                title: Text(
                  item.medicineName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(_stockDescription(item)),
                trailing: StatusPill(
                  label: _readable(item.stockStatus),
                  color: item.stockStatus == 'out_of_stock'
                      ? Theme.of(context).colorScheme.error
                      : Theme.of(context).colorScheme.tertiary,
                ),
              ),
            if (items.length > visible.length)
              TextButton(
                onPressed: onManage,
                child: Text('${items.length - visible.length} more alerts'),
              ),
          ],
        ),
      );
    },
  );
}

class _LoadingCard extends StatelessWidget {
  const _LoadingCard({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          const SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
    ),
  );
}

class _SectionError extends StatelessWidget {
  const _SectionError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Row(
        children: [
          Icon(
            Icons.cloud_off_outlined,
            color: Theme.of(context).colorScheme.error,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(message, maxLines: 3, overflow: TextOverflow.ellipsis),
          ),
          IconButton(
            tooltip: 'Retry section',
            onPressed: onRetry,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
    ),
  );
}

String _todayLabel() {
  const weekdays = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];
  const months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];
  final now = DateTime.now();
  return '${weekdays[now.weekday - 1]}, ${months[now.month - 1]} ${now.day}';
}

String _greeting() {
  final hour = DateTime.now().hour;
  if (hour < 12) return 'Good morning';
  if (hour < 17) return 'Good afternoon';
  return 'Good evening';
}

String _partOfDay(String time) {
  final hour = int.tryParse(time.split(':').first) ?? 0;
  if (hour < 12) return 'Morning';
  if (hour < 17) return 'Afternoon';
  if (hour < 21) return 'Evening';
  return 'Night';
}

String _timeLabel(BuildContext context, String value) {
  final parts = value.split(':');
  if (parts.length < 2) return value;
  final hour = int.tryParse(parts[0]);
  final minute = int.tryParse(parts[1]);
  if (hour == null || minute == null) return value;
  return TimeOfDay(hour: hour, minute: minute).format(context);
}

String _clockTime(BuildContext context, DateTime value) =>
    TimeOfDay.fromDateTime(value).format(context);

String _statusLabel(String status) => switch (status) {
  'taken' => 'Taken',
  'skipped' => 'Skipped',
  'missed' => 'Missed',
  'scheduled' => 'Scheduled',
  _ => 'Status unknown',
};

IconData _statusIcon(String status) => switch (status) {
  'taken' => Icons.check_circle_outline,
  'skipped' => Icons.remove_circle_outline,
  'missed' => Icons.error_outline,
  _ => Icons.schedule,
};

Color _statusColor(BuildContext context, String status) => switch (status) {
  'taken' => Theme.of(context).colorScheme.primary,
  'missed' => Theme.of(context).colorScheme.error,
  'skipped' => Theme.of(context).colorScheme.tertiary,
  _ => Theme.of(context).colorScheme.secondary,
};

String _errorMessage(Object error, String fallback) =>
    error is AppException ? error.message : fallback;

String _stockDescription(MedicationStock stock) {
  final details = <String>[
    if (stock.currentQuantity != null)
      'Remaining: ${stock.currentQuantity} ${stock.quantityUnit ?? ''}'.trim(),
    if (stock.estimatedDaysRemaining != null)
      'Estimated ${stock.estimatedDaysRemaining} days left',
    if (stock.estimatedRunOutDate != null)
      'Runs out ${_dateOnly(stock.estimatedRunOutDate!)}',
  ];
  return details.isEmpty
      ? 'Stock details are not available.'
      : details.join(' · ');
}

String _readable(String value) => value
    .split('_')
    .map(
      (part) =>
          part.isEmpty ? part : '${part[0].toUpperCase()}${part.substring(1)}',
    )
    .join(' ');

String _dateOnly(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-'
    '${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';
