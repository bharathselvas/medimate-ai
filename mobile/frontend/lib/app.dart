import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/routing/app_router.dart';
import 'core/theme/app_theme.dart';
import 'features/home/data/dose_event_providers.dart';
import 'features/home/providers.dart';
import 'features/medications/providers.dart';
import 'features/reminders/data/reminder_notifications.dart';
import 'features/reminders/providers.dart';

class MediMateApp extends ConsumerStatefulWidget {
  const MediMateApp({super.key});

  @override
  ConsumerState<MediMateApp> createState() => _MediMateAppState();
}

class _MediMateAppState extends ConsumerState<MediMateApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _initializeReminders());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(
        ref
            .read(reminderNotificationControllerProvider.notifier)
            .refreshAfterResume(),
      );
    }
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    unawaited(
      ref
          .read(reminderNotificationControllerProvider.notifier)
          .refreshAfterResume(),
    );
  }

  Future<void> _initializeReminders() async {
    final payload = await ref
        .read(reminderNotificationControllerProvider.notifier)
        .initialize(onTap: _handleNotificationTap);
    _handleNotificationTap(payload);
  }

  void _handleNotificationTap(String? payload) {
    final eventId = doseEventIdFromNotificationPayload(payload);
    if (eventId == null || !mounted) return;
    if (isTakenNotificationAction(payload)) {
      unawaited(_markTaken(eventId));
      return;
    }
    ref.read(appRouterProvider).go('/dose-events/$eventId');
  }

  Future<void> _markTaken(int eventId) async {
    try {
      await ref
          .read(doseEventRepositoryProvider)
          .updateStatus(eventId, 'taken');
      if (!mounted) return;
      ref
        ..invalidate(todayDosesProvider)
        ..invalidate(doseEventProvider(eventId))
        ..invalidate(lowStockProvider);
      ref.read(appRouterProvider).go('/home');
      await ref
          .read(reminderNotificationControllerProvider.notifier)
          .onLocalDataChanged();
    } on Exception {
      // Show the dose so the user can confirm it by hand.
      if (mounted) ref.read(appRouterProvider).go('/dose-events/$eventId');
    }
  }

  @override
  Widget build(BuildContext context) {
    final router = ref.watch(appRouterProvider);
    return MaterialApp.router(
      title: 'MediMate AI',
      theme: AppTheme.light,
      routerConfig: router,
      debugShowCheckedModeBanner: false,
    );
  }
}
