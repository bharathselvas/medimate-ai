import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medimate_ai/core/config/gemini_key.dart';
import 'package:medimate_ai/features/reminders/data/reminder_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a saved Gemini key is restored and can be removed', () async {
    SharedPreferences.setMockInitialValues({});
    final first = ProviderContainer();
    await first.read(geminiApiKeyProvider.notifier).save('  user-key  ');
    expect(first.read(geminiApiKeyProvider), 'user-key');
    first.dispose();

    final second = ProviderContainer();
    addTearDown(second.dispose);
    second.read(geminiApiKeyProvider);
    await pumpEventQueue();
    expect(second.read(geminiApiKeyProvider), 'user-key');

    await second.read(geminiApiKeyProvider.notifier).save('');
    expect(second.read(geminiApiKeyProvider), isEmpty);
  });

  test('only the "I took it" action marks a dose as taken', () {
    String payload(Map<String, Object> extra) =>
        jsonEncode({'kind': 'medication_dose', 'dose_event_id': 7, ...extra});

    expect(isTakenNotificationAction(payload({})), isFalse);
    expect(isTakenNotificationAction(payload({'action': 'taken'})), isTrue);
    expect(isTakenNotificationAction('not json'), isFalse);
    expect(
      doseEventIdFromNotificationPayload(
        jsonEncode({'kind': 'medication_snooze', 'dose_event_id': 7}),
      ),
      7,
    );
  });
}
