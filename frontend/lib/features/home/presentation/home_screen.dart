import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/widgets/feedback_widgets.dart';
import '../../medications/data/medication.dart';
import '../../medications/data/medication_management_models.dart';
import '../../medications/providers.dart';
import '../../profile/data/profile_models.dart';
import '../../profile/providers.dart';
import '../../safety/data/safety_assessment.dart';
import '../../safety/providers.dart';
import '../data/dose_event.dart';
import '../providers.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  @override
  Widget build(BuildContext context) {
    final medications = ref.watch(medicationsProvider);
    final doses = ref.watch(todayDosesProvider);
    final profile = ref.watch(profileProvider);
    final stock = ref.watch(lowStockProvider);
    final safety = ref.watch(safetyAssessmentProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('MediMate AI'),
        actions: [
          IconButton(
            tooltip: 'Refresh dashboard',
            onPressed: _refresh,
            icon: const Icon(Icons.refresh),
          ),
          IconButton(
            tooltip: 'Profile',
            onPressed: () => context.go('/profile'),
            icon: const Icon(Icons.person_outline),
          ),
          IconButton(
            tooltip: 'Scan prescription',
            onPressed: () => context.push('/prescriptions/scan'),
            icon: const Icon(Icons.document_scanner_outlined),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1000),
          child: RefreshIndicator(
            onRefresh: _refresh,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 36),
              children: [
                _Greeting(
                  profile: profile,
                  onProfile: () => context.go('/profile'),
                  onRetryProfile: () => ref.invalidate(profileProvider),
                ),
                const SizedBox(height: 24),
                SectionHeading(
                  'Today’s schedule',
                  trailing: TextButton(
                    key: const Key('home-view-reminders'),
                    onPressed: () => context.push('/reminders'),
                    child: const Text('View reminders'),
                  ),
                ),
                const SizedBox(height: 8),
                _TodaySchedule(
                  doses: doses,
                  onRetry: () => ref.invalidate(todayDosesProvider),
                  onOpenDose: (dose) =>
                      context.push('/local-dose-events/${dose.id}'),
                  onReminders: () => context.push('/reminders'),
                ),
                const SizedBox(height: 20),
                SectionHeading('Today’s progress'),
                const SizedBox(height: 8),
                _AdherenceSummary(doses: doses),
                const SizedBox(height: 20),
                SectionHeading(
                  'Active medicines',
                  trailing: TextButton(
                    onPressed: () => context.go('/medicines'),
                    child: const Text('View all'),
                  ),
                ),
                const SizedBox(height: 8),
                _ActiveMedicines(
                  medications: medications,
                  onRetry: () => ref.invalidate(medicationsProvider),
                  onOpenMedicine: (medication) =>
                      context.push('/medicines/${medication.id}'),
                  onAddMedicine: () => context.push('/medicines/new'),
                  onMedicines: () => context.go('/medicines'),
                ),
                const SizedBox(height: 20),
                SectionHeading(
                  'Stock and refill alerts',
                  trailing: TextButton(
                    onPressed: () => context.go('/medicines'),
                    child: const Text('Manage'),
                  ),
                ),
                const SizedBox(height: 8),
                _LowStockSection(
                  stock: stock,
                  onRetry: () => ref.invalidate(lowStockProvider),
                  onOpenMedicine: (item) =>
                      context.push('/medicines/${item.medicationId}'),
                  onManage: () => context.go('/medicines'),
                ),
                const SizedBox(height: 20),
                SectionHeading(
                  'Safety overview',
                  trailing: TextButton(
                    onPressed: () => context.go('/safety'),
                    child: const Text('Review'),
                  ),
                ),
                const SizedBox(height: 8),
                _SafetySummary(
                  safety: safety,
                  onRetry: () => ref.invalidate(safetyAssessmentProvider),
                  onOpenSafety: () => context.go('/safety'),
                ),
                const SizedBox(height: 20),
                _QuickActions(
                  onAddMedicine: () => context.push('/medicines/new'),
                  onMedicines: () => context.go('/medicines'),
                  onAssistant: () => context.go('/assistant'),
                  onReminders: () => context.push('/reminders'),
                  onScan: () => context.push('/prescriptions/scan'),
                  onPrescriptionHistory: () => context.push('/prescriptions'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _refresh() async {
    final results = await Future.wait<bool>([
      _refreshRequest(ref.refresh(medicationsProvider.future)),
      _refreshRequest(ref.refresh(todayDosesProvider.future)),
      _refreshRequest(ref.refresh(profileProvider.future)),
      _refreshRequest(ref.refresh(lowStockProvider.future)),
      _refreshRequest(ref.refresh(safetyAssessmentProvider.future)),
    ]);
    if (mounted && results.contains(false)) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Some dashboard information could not be refreshed. '
              'Failed sections are marked below.',
            ),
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
  const _Greeting({
    required this.profile,
    required this.onProfile,
    required this.onRetryProfile,
  });

  final AsyncValue<HealthProfile?> profile;
  final VoidCallback onProfile;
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
        const SizedBox(height: 6),
        Text(
          'Your care, in one place.',
          style: theme.textTheme.bodyLarge?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        if (profile.hasError)
          TextButton.icon(
            onPressed: onRetryProfile,
            icon: const Icon(Icons.person_outline),
            label: const Text('Profile details unavailable · Retry'),
          )
        else
          TextButton.icon(
            key: const Key('home-profile-link'),
            onPressed: onProfile,
            icon: const Icon(Icons.person_outline),
            label: const Text('View profile'),
          ),
      ],
    );
  }
}

class _QuickActions extends StatelessWidget {
  const _QuickActions({
    required this.onAddMedicine,
    required this.onMedicines,
    required this.onAssistant,
    required this.onReminders,
    required this.onScan,
    required this.onPrescriptionHistory,
  });

  final VoidCallback onAddMedicine;
  final VoidCallback onMedicines;
  final VoidCallback onAssistant;
  final VoidCallback onReminders;
  final VoidCallback onScan;
  final VoidCallback onPrescriptionHistory;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Quick actions', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _ActionButton(
                key: const Key('home-action-add-medicine'),
                label: 'Add medicine',
                icon: Icons.add_circle_outline,
                onPressed: onAddMedicine,
              ),
              _ActionButton(
                key: const Key('home-action-medicines'),
                label: 'My medicines',
                icon: Icons.medication_outlined,
                onPressed: onMedicines,
              ),
              _ActionButton(
                key: const Key('home-action-assistant'),
                label: 'AI Assistant',
                icon: Icons.chat_bubble_outline,
                onPressed: onAssistant,
              ),
              _ActionButton(
                key: const Key('home-action-reminders'),
                label: 'Reminders',
                icon: Icons.notifications_outlined,
                onPressed: onReminders,
              ),
              _ActionButton(
                key: const Key('home-action-scan-prescription'),
                label: 'Scan prescription',
                icon: Icons.document_scanner_outlined,
                onPressed: onScan,
              ),
              _ActionButton(
                key: const Key('home-action-prescription-history'),
                label: 'Prescription history',
                icon: Icons.receipt_long_outlined,
                onPressed: onPrescriptionHistory,
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    onPressed: onPressed,
    icon: Icon(icon),
    label: Text(label),
  );
}

class _TodaySchedule extends StatelessWidget {
  const _TodaySchedule({
    required this.doses,
    required this.onRetry,
    required this.onOpenDose,
    required this.onReminders,
  });

  final AsyncValue<List<DoseEvent>> doses;
  final VoidCallback onRetry;
  final ValueChanged<DoseEvent> onOpenDose;
  final VoidCallback onReminders;

  @override
  Widget build(BuildContext context) => doses.when(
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
                const Expanded(
                  child: Text(
                    'No dose records for today. Your schedule will appear here '
                    'when dose events are generated from your local schedule.',
                  ),
                ),
              ],
            ),
          ),
        );
      }
      final visible = items.take(6).toList();
      return Card(
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            for (var index = 0; index < visible.length; index++) ...[
              if (index > 0) const Divider(height: 1, indent: 72),
              _DoseTile(dose: visible[index], onTap: onOpenDose),
            ],
            if (items.length > visible.length)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  onPressed: onReminders,
                  child: Text('${items.length - visible.length} more doses'),
                ),
              ),
          ],
        ),
      );
    },
  );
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
      leading: CircleAvatar(
        backgroundColor: theme.colorScheme.secondaryContainer,
        child: Icon(
          _statusIcon(dose.status),
          color: _statusColor(context, dose.status),
        ),
      ),
      title: Text(
        dose.medicationName,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        '${_timeLabel(context, dose.scheduledTime)} · '
        '${dose.quantity} ${dose.unit}'
        '${actualTime == null ? '' : '\nTaken at ${_clockTime(context, actualTime)}'}',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: StatusPill(
        label: _statusLabel(dose.status),
        icon: _statusIcon(dose.status),
        color: _statusColor(context, dose.status),
      ),
    );
  }
}

class _AdherenceSummary extends StatelessWidget {
  const _AdherenceSummary({required this.doses});

  final AsyncValue<List<DoseEvent>> doses;

  @override
  Widget build(BuildContext context) => doses.when(
    loading: () => const _LoadingCard(label: 'Loading dose progress'),
    error: (error, _) => const SizedBox.shrink(),
    data: (items) {
      final counts = <String, int>{
        'Taken': items.where((dose) => dose.status == 'taken').length,
        'Skipped': items.where((dose) => dose.status == 'skipped').length,
        'Missed': items.where((dose) => dose.status == 'missed').length,
        'Remaining': items.where((dose) => dose.status == 'scheduled').length,
      };
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final entry in counts.entries)
                    _ProgressChip(label: entry.key, count: entry.value),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                items.isEmpty
                    ? 'Adherence details will appear when local dose records exist.'
                    : 'Counts reflect today’s dose records. Remaining means the dose status is still scheduled.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _ProgressChip extends StatelessWidget {
  const _ProgressChip({required this.label, required this.count});

  final String label;
  final int count;

  @override
  Widget build(BuildContext context) => Chip(
    avatar: Text('$count', style: Theme.of(context).textTheme.labelLarge),
    label: Text(label),
  );
}

class _ActiveMedicines extends StatelessWidget {
  const _ActiveMedicines({
    required this.medications,
    required this.onRetry,
    required this.onOpenMedicine,
    required this.onAddMedicine,
    required this.onMedicines,
  });

  final AsyncValue<List<Medication>> medications;
  final VoidCallback onRetry;
  final ValueChanged<Medication> onOpenMedicine;
  final VoidCallback onAddMedicine;
  final VoidCallback onMedicines;

  @override
  Widget build(BuildContext context) => medications.when(
    loading: () => const _LoadingCard(label: 'Loading active medicines'),
    error: (error, _) => _SectionError(
      message: _errorMessage(error, 'Could not load active medicines.'),
      onRetry: onRetry,
    ),
    data: (items) {
      final active = items.where((item) => item.status == 'active').toList();
      if (active.isEmpty) {
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                const Expanded(child: Text('Your medication list is empty.')),
                TextButton.icon(
                  onPressed: onAddMedicine,
                  icon: const Icon(Icons.add),
                  label: const Text('Add'),
                ),
              ],
            ),
          ),
        );
      }
      final visible = active.take(4).toList();
      return Card(
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            ListTile(
              leading: const Icon(Icons.medication_outlined),
              title: Text(
                '${active.length} active ${active.length == 1 ? 'medicine' : 'medicines'}',
              ),
              subtitle: const Text('From your current medication records'),
            ),
            for (final medication in visible)
              ListTile(
                key: Key('home-medication-${medication.id}'),
                onTap: () => onOpenMedicine(medication),
                leading: const Icon(Icons.chevron_right),
                title: Text(
                  medication.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  [
                        if (medication.strength?.isNotEmpty == true)
                          medication.strength!,
                        if (medication.frequency?.isNotEmpty == true)
                          medication.frequency!,
                      ].join(' · ').isEmpty
                      ? 'Details not recorded'
                      : [
                          if (medication.strength?.isNotEmpty == true)
                            medication.strength!,
                          if (medication.frequency?.isNotEmpty == true)
                            medication.frequency!,
                        ].join(' · '),
                ),
              ),
            if (active.length > visible.length)
              TextButton(
                onPressed: onMedicines,
                child: Text('${active.length - visible.length} more medicines'),
              ),
          ],
        ),
      );
    },
  );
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
      if (items.isEmpty) {
        return const _InformationCard(
          icon: Icons.inventory_2_outlined,
          message:
              'No local low-stock records were found. This does not '
              'estimate stock for medicines without stock information.',
        );
      }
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

class _SafetySummary extends StatelessWidget {
  const _SafetySummary({
    required this.safety,
    required this.onRetry,
    required this.onOpenSafety,
  });

  final AsyncValue<SafetyAssessment> safety;
  final VoidCallback onRetry;
  final VoidCallback onOpenSafety;

  @override
  Widget build(BuildContext context) => safety.when(
    loading: () => const _LoadingCard(label: 'Loading safety summary'),
    error: (error, _) => _SectionError(
      message: _errorMessage(error, 'Safety information is unavailable.'),
      onRetry: onRetry,
    ),
    data: (assessment) {
      final colors = Theme.of(context).colorScheme;
      final interactionStatus = _interactionStatus(
        assessment.interactionStatus,
      );
      return Card(
        color: colors.surfaceContainerHigh,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Assessment: ${_readable(assessment.assessmentStatus)}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Text(
                assessment.findingCount == 0
                    ? 'No findings were returned by the available checks. '
                          'This is not a medical clearance.'
                    : '${assessment.findingCount} finding${assessment.findingCount == 1 ? '' : 's'} returned. '
                          'Review details in the Safety dashboard.',
              ),
              if (assessment.unresolvedCount > 0) ...[
                const SizedBox(height: 6),
                Text(
                  '${assessment.unresolvedCount} medication or allergy identity '
                  '${assessment.unresolvedCount == 1 ? 'is' : 'are'} unresolved.',
                ),
              ],
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(
                    assessment.interactionStatus == 'unavailable'
                        ? Icons.info_outline
                        : Icons.fact_check_outlined,
                    color: colors.tertiary,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: Text(interactionStatus)),
                ],
              ),
              const SizedBox(height: 10),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton.icon(
                  onPressed: onOpenSafety,
                  icon: const Icon(Icons.arrow_forward),
                  label: const Text('Open Safety dashboard'),
                ),
              ),
            ],
          ),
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

class _InformationCard extends StatelessWidget {
  const _InformationCard({required this.icon, required this.message});

  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(15),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: Theme.of(context).colorScheme.tertiary),
          const SizedBox(width: 10),
          Expanded(child: Text(message)),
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

String _interactionStatus(String status) => switch (status) {
  'unavailable' => 'Interaction checking unavailable. Medication interactions could not be verified.',
  'unresolved' => 'Interaction check incomplete because one or more medication identities are unresolved.',
  'records_found' => 'Interaction records were returned. Review the Safety dashboard for details.',
  'no_verified_record' => 'No verified interaction record was returned; this does not confirm the combination is safe.',
  _ => 'Interaction check status: ${_readable(status)}',
};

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
