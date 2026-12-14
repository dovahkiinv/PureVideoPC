import 'package:flutter_test/flutter_test.dart';
import 'package:purevideo/core/config/app_update_config.dart';

void main() {
  test('the update manifest is read from the PureVideoPC main branch', () {
    expect(
      AppUpdateConfig.manifestUrl,
      'https://raw.githubusercontent.com/dovahkiinv/PureVideoPC/main/app_updates.json',
    );
  });
}
