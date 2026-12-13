import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/assistant/presentation/assistant_screen.dart';
import '../../features/home/presentation/home_screen.dart';
import '../../features/medications/presentation/medications_screen.dart';
import '../../features/medications/presentation/medication_detail_screen.dart';
import '../../features/medications/presentation/medication_form_screen.dart';
import '../../features/medications/presentation/schedule_form_screen.dart';
import '../../features/medications/data/medication.dart';
import '../../features/medications/data/medication_management_models.dart';
import '../../features/prescriptions/presentation/prescription_history_screen.dart';
import '../../features/prescriptions/presentation/prescription_review_screen.dart';
import '../../features/prescriptions/presentation/prescription_scan_screen.dart';
import '../../features/profile/presentation/profile_screen.dart';
import '../../features/reminders/presentation/reminders_screen.dart';
import '../../features/reminders/presentation/dose_history_screen.dart';
import '../../features/reminders/presentation/notification_dose_screen.dart';
import '../../features/reminders/presentation/reminder_settings_screen.dart';
import '../../features/safety/presentation/safety_screen.dart';

final appRouterProvider = Provider<GoRouter>((ref) {
  final router = GoRouter(
    initialLocation: '/home',
    routes: [
      GoRoute(path: '/', redirect: (context, state) => '/home'),
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            AppNavigationShell(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/home',
                builder: (context, state) => const HomeScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/medicines',
                builder: (context, state) => const MedicationsScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/assistant',
                builder: (context, state) => const AssistantScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/safety',
                builder: (context, state) => const SafetyScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/profile',
                builder: (context, state) => const ProfileScreen(),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/medicines/new',
        builder: (context, state) => const MedicationFormScreen(),
      ),
      GoRoute(
        path: '/medicines/:medicationId/edit',
        builder: (context, state) {
          final medicationId = int.tryParse(
            state.pathParameters['medicationId'] ?? '',
          );
          return MedicationFormScreen(
            medicationId: medicationId,
            initialMedication: state.extra is Medication
                ? state.extra! as Medication
                : null,
          );
        },
      ),
      GoRoute(
        path: '/medicines/:medicationId/schedules/new',
        builder: (context, state) {
          final medicationId = int.tryParse(
            state.pathParameters['medicationId'] ?? '',
          );
          if (medicationId == null) {
            return const Scaffold(
              body: Center(child: Text('Invalid medicine identifier')),
            );
          }
          return ScheduleFormScreen(medicationId: medicationId);
        },
      ),
      GoRoute(
        path: '/medicines/:medicationId/schedules/:scheduleId/edit',
        builder: (context, state) {
          final medicationId = int.tryParse(
            state.pathParameters['medicationId'] ?? '',
          );
          final schedule = state.extra;
          if (medicationId == null || schedule is! MedicationSchedule) {
            return const Scaffold(
              body: Center(child: Text('Schedule details are unavailable')),
            );
          }
          return ScheduleFormScreen(
            medicationId: medicationId,
            schedule: schedule,
          );
        },
      ),
      GoRoute(
        path: '/medicines/:medicationId/dose-history',
        builder: (context, state) {
          final medicationId = int.tryParse(
            state.pathParameters['medicationId'] ?? '',
          );
          if (medicationId == null) {
            return const Scaffold(
              body: Center(child: Text('Invalid medicine identifier')),
            );
          }
          return DoseHistoryScreen(medicationId: medicationId);
        },
      ),
      GoRoute(
        path: '/medicines/:medicationId',
        builder: (context, state) {
          final medicationId = int.tryParse(
            state.pathParameters['medicationId'] ?? '',
          );
          if (medicationId == null) {
            return const Scaffold(
              body: Center(child: Text('Invalid medicine identifier')),
            );
          }
          return MedicationDetailScreen(medicationId: medicationId);
        },
      ),
      GoRoute(
        path: '/reminders',
        builder: (context, state) => const RemindersScreen(),
      ),
      GoRoute(
        path: '/reminder-settings',
        builder: (context, state) => const ReminderSettingsScreen(),
      ),
      GoRoute(
        path: '/local-dose-events/:eventId',
        builder: (context, state) {
          final eventId = int.tryParse(state.pathParameters['eventId'] ?? '');
          if (eventId == null || eventId < 1) {
            return const Scaffold(
              body: Center(child: Text('Invalid dose event identifier')),
            );
          }
          return NotificationDoseScreen(eventId: eventId);
        },
      ),
      GoRoute(
        path: '/dose-events/:eventId',
        builder: (context, state) {
          final eventId = int.tryParse(state.pathParameters['eventId'] ?? '');
          if (eventId == null || eventId < 1) {
            return const Scaffold(
              body: Center(child: Text('Invalid dose event identifier')),
            );
          }
          return NotificationDoseScreen(eventId: eventId);
        },
      ),
      GoRoute(
        path: '/prescriptions/scan',
        builder: (context, state) => const PrescriptionScanScreen(),
      ),
      GoRoute(
        path: '/prescriptions',
        builder: (context, state) => const PrescriptionHistoryScreen(),
      ),
      GoRoute(
        path: '/prescriptions/:prescriptionId/review',
        builder: (context, state) {
          final prescriptionId = int.tryParse(
            state.pathParameters['prescriptionId'] ?? '',
          );
          if (prescriptionId == null || prescriptionId < 1) {
            return const Scaffold(
              body: Center(child: Text('Invalid prescription identifier')),
            );
          }
          return PrescriptionReviewScreen(prescriptionId: prescriptionId);
        },
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});

class AppNavigationShell extends StatelessWidget {
  const AppNavigationShell({required this.navigationShell, super.key});

  final StatefulNavigationShell navigationShell;

  static const _destinations = [
    _NavigationDestination('Today', Icons.today_outlined, Icons.today),
    _NavigationDestination(
      'My Medicines',
      Icons.medication_outlined,
      Icons.medication,
    ),
    _NavigationDestination(
      'AI Assistant',
      Icons.chat_bubble_outline,
      Icons.chat_bubble,
    ),
    _NavigationDestination(
      'Safety',
      Icons.health_and_safety_outlined,
      Icons.health_and_safety,
    ),
    _NavigationDestination('Profile', Icons.person_outline, Icons.person),
  ];

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      if (constraints.maxWidth >= 760) {
        return Scaffold(
          body: Row(
            children: [
              NavigationRail(
                selectedIndex: navigationShell.currentIndex,
                onDestinationSelected: _goToBranch,
                labelType: constraints.maxWidth >= 1100
                    ? NavigationRailLabelType.all
                    : NavigationRailLabelType.selected,
                leading: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  child: Icon(
                    Icons.health_and_safety_outlined,
                    color: Theme.of(context).colorScheme.primary,
                    size: 30,
                  ),
                ),
                destinations: [
                  for (final item in _destinations)
                    NavigationRailDestination(
                      icon: Icon(item.icon),
                      selectedIcon: Icon(item.selectedIcon),
                      label: Text(item.label, key: Key('nav-${item.label}')),
                    ),
                ],
              ),
              const VerticalDivider(width: 1),
              Expanded(child: navigationShell),
            ],
          ),
        );
      }
      // Phones show three large targets; the rest sit behind "More".
      return Scaffold(
        body: navigationShell,
        bottomNavigationBar: NavigationBar(
          height: 80,
          selectedIndex: navigationShell.currentIndex < _primaryCount
              ? navigationShell.currentIndex
              : _primaryCount,
          onDestinationSelected: (index) =>
              index < _primaryCount ? _goToBranch(index) : _showMore(context),
          destinations: [
            for (final item in _destinations.take(_primaryCount))
              NavigationDestination(
                key: Key('nav-${item.label}'),
                icon: Icon(item.icon),
                selectedIcon: Icon(item.selectedIcon),
                label: item.label,
              ),
            const NavigationDestination(
              key: Key('nav-More'),
              icon: Icon(Icons.more_horiz),
              label: 'More',
            ),
          ],
        ),
      );
    },
  );

  static const _primaryCount = 2;

  void _showMore(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = _primaryCount; i < _destinations.length; i++)
              ListTile(
                key: Key('nav-${_destinations[i].label}'),
                leading: Icon(_destinations[i].icon, size: 32),
                title: Text(
                  _destinations[i].label,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                minTileHeight: 64,
                onTap: () {
                  Navigator.pop(sheetContext);
                  _goToBranch(i);
                },
              ),
          ],
        ),
      ),
    );
  }

  void _goToBranch(int index) {
    navigationShell.goBranch(
      index,
      initialLocation: index == navigationShell.currentIndex,
    );
  }
}

class _NavigationDestination {
  const _NavigationDestination(this.label, this.icon, this.selectedIcon);

  final String label;
  final IconData icon;
  final IconData selectedIcon;
}
