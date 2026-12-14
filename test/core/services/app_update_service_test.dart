import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:purevideo/core/services/app_update_service.dart';

void main() {
  group('AppUpdateService.parsePublishedUpdates', () {
    test('reads Android and Windows release entries', () {
      final updates = AppUpdateService.parsePublishedUpdates(jsonEncode({
        'release': {
          'id': 'android-2',
          'name': 'PureVideo Android 2',
          'version': '1.0.2',
          'buildNumber': 2,
          'description': '',
          'channel': 'release',
          'sourceType': 'release_asset',
          'sourceLabel': 'APK',
          'downloadUrl': 'https://example.com/purevideo.apk',
          'isZip': false,
        },
        'windows': {
          'release': {
            'id': 'windows-2',
            'name': 'PureVideo Windows 2',
            'version': '1.0.2',
            'buildNumber': 2,
            'description': '',
            'channel': 'release',
            'sourceType': 'release_asset',
            'sourceLabel': 'Windows ZIP',
            'downloadUrl': 'https://example.com/purevideo-windows.zip',
            'isZip': true,
          },
        },
      }));

      expect(updates.keys, containsAll(['release', 'windows_release']));
      expect(updates['windows_release']!.isZip, isTrue);
    });

    test('ignores Windows entries that are not ZIP packages', () {
      final updates = AppUpdateService.parsePublishedUpdates(jsonEncode({
        'windows': {
          'release': {
            'id': 'windows-2',
            'name': 'PureVideo Windows 2',
            'version': '1.0.2',
            'buildNumber': 2,
            'description': '',
            'channel': 'release',
            'sourceType': 'release_asset',
            'sourceLabel': 'Windows installer',
            'downloadUrl': 'https://example.com/purevideo-windows.exe',
            'isZip': false,
          },
        },
      }));

      expect(updates, isEmpty);
    });
  });
}
