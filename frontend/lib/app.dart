import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/routing/app_router.dart';
import 'core/theme/app_theme.dart';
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
    ref.read(appRouterProvider).go('/dose-events/$eventId');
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
