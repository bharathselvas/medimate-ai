import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/feedback_widgets.dart';
import 'gemini_key_card.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Settings')),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 700),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 32),
          children: [
            const SectionHeading('AI features (Gemini)'),
            const SizedBox(height: 8),
            const GeminiKeyCard(),
            const SizedBox(height: 22),
            const SectionHeading('Reminders'),
            const SizedBox(height: 8),
            Card(
              child: ListTile(
                key: const Key('settings-reminders'),
                leading: const Icon(Icons.notifications_outlined),
                title: const Text('Reminder settings'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push('/reminder-settings'),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
