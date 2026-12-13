import 'package:shared_preferences/shared_preferences.dart';

const personalContextSharingPreferenceKey =
    'assistant_personal_context_sharing_enabled';

class PersonalContextConsentStore {
  const PersonalContextConsentStore();

  Future<bool> isEnabled() async {
    final preferences = await SharedPreferences.getInstance();
    return preferences.getBool(personalContextSharingPreferenceKey) ?? false;
  }

  Future<void> setEnabled(bool enabled) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool(personalContextSharingPreferenceKey, enabled);
  }
}
