import 'package:flutter_test/flutter_test.dart';
import 'package:musly/services/offline_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../bootstrap.dart';

void main() {
  initializeTestEnvironment();

  test('callers that ask at the same time share one scan of the downloads',
      () async {
    SharedPreferences.setMockInitialValues({});
    final offline = OfflineService();
    final before = offline.scans;

    await Future.wait([for (var i = 0; i < 5; i++) offline.initialize()]);
    expect(offline.scans - before, 1);

    // A later call scans again, as before: the folder may have changed.
    await offline.initialize();
    expect(offline.scans - before, 2);
  });
}
