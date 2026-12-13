import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Android release manifest grants API networking without cleartext', () {
    final mainManifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    final debugManifest = File('android/app/src/debug/AndroidManifest.xml')
        .readAsStringSync();

    expect(mainManifest, contains('android.permission.INTERNET'));
    expect(mainManifest, isNot(contains('usesCleartextTraffic')));
    expect(debugManifest, contains('usesCleartextTraffic="true"'));
  });
}
