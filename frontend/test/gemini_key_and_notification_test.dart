import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:medimate_ai/app.dart';
import 'package:medimate_ai/core/config/gemini_key.dart';
import 'package:medimate_ai/features/home/providers.dart';
import 'package:medimate_ai/features/medications/providers.dart';
import 'package:medimate_ai/features/profile/providers.dart';
import 'package:medimate_ai/features/reminders/data/reminder_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a saved key is ready on the first read after a restart', () async {
    SharedPreferences.setMockInitialValues({});
    final first = ProviderContainer();
    await first.read(geminiApiKeyProvider.notifier).save('  user-key  ');
    expect(first.read(geminiApiKeyProvider), 'user-key');
    first.dispose();

    final saved = await loadSavedGeminiApiKey();
    final second = ProviderContainer(
      overrides: [savedGeminiApiKeyProvider.overrideWithValue(saved)],
    );
    addTearDown(second.dispose);
    expect(second.read(geminiApiKeyProvider), 'user-key');

    await second.read(geminiApiKeyProvider.notifier).save('');
    expect(second.read(geminiApiKeyProvider), isEmpty);
    expect(await loadSavedGeminiApiKey(), isEmpty);
  });

  test('the key check tells a bad key from being offline', () async {
    Future<GeminiKeyCheck> check(int? status, {String key = 'k'}) {
      final dio = Dio()..httpClientAdapter = _StatusAdapter(status);
      return checkGeminiApiKey(dio, key);
    }

    expect(await check(200), GeminiKeyCheck.works);
    expect(await check(400), GeminiKeyCheck.rejected);
    expect(await check(403), GeminiKeyCheck.rejected);
    expect(await check(503), GeminiKeyCheck.unverified);
    expect(await check(null), GeminiKeyCheck.unverified);
    expect(await check(200, key: 'two words'), GeminiKeyCheck.rejected);
  });

  testWidgets('Settings saves a pasted key, refuses a bad one and removes it', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        geminiKeyCheckProvider.overrideWithValue(
          (key) async => key == 'good-key'
              ? GeminiKeyCheck.works
              : GeminiKeyCheck.rejected,
        ),
        todayDosesProvider.overrideWith((ref) async => []),
        lowStockProvider.overrideWith((ref) async => []),
        profileProvider.overrideWith((ref) async => null),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MediMateApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('home-settings')));
    await tester.pumpAndSettle();

    Future<void> save(String key) async {
      await tester.enterText(find.byKey(const Key('gemini-key-field')), key);
      await tester.ensureVisible(find.byKey(const Key('gemini-key-save')));
      await tester.tap(find.byKey(const Key('gemini-key-save')));
      await tester.pumpAndSettle();
    }

    await save('bad-key');
    expect(find.textContaining('rejected'), findsOneWidget);
    expect(container.read(geminiApiKeyProvider), isEmpty);

    await save('good-key');
    expect(find.text('Key works. Saved.'), findsOneWidget);
    expect(container.read(geminiApiKeyProvider), 'good-key');

    await tester.ensureVisible(find.byKey(const Key('gemini-key-remove')));
    await tester.tap(find.byKey(const Key('gemini-key-remove')));
    await tester.pumpAndSettle();
    expect(container.read(geminiApiKeyProvider), isEmpty);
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

/// Answers with [status], or fails like a lost connection when it is null.
class _StatusAdapter implements HttpClientAdapter {
  _StatusAdapter(this.status);

  final int? status;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final status = this.status;
    if (status == null) {
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'offline',
      );
    }
    return ResponseBody.fromString('{}', status);
  }

  @override
  void close({bool force = false}) {}
}
