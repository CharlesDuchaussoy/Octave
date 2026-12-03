import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musly/octave/platform.dart';
import 'package:musly/services/transcoding_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../bootstrap.dart';

void main() {
  initializeTestEnvironment();

  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('only phones and tablets can be on mobile data', () {
    for (final platform in TargetPlatform.values) {
      debugDefaultTargetPlatformOverride = platform;
      expect(hasMobileData,
          platform == TargetPlatform.android || platform == TargetPlatform.iOS,
          reason: platform.name);
    }
  });

  Future<TranscodingService> service() async {
    SharedPreferences.setMockInitialValues({
      'transcoding_enabled': true,
      'transcoding_wifi_bitrate': 320,
      'transcoding_mobile_bitrate': 128,
      // Saved as mobile data by an older version.
      'transcoding_connection_type': ConnectionType.mobile.index,
    });
    final s = TranscodingService();
    await s.ready;
    return s;
  }

  test('a computer always streams at its one quality, never the mobile one',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final s = await service();
    expect(s.getCurrentBitrate(), 320);

    s.updateConnectionType([ConnectivityResult.vpn]);
    expect(s.currentConnectionType, ConnectionType.wifi);
    s.updateConnectionType([ConnectivityResult.none]);
    expect(s.getCurrentBitrate(), 320);
  });

  test('a phone still switches to the mobile quality off Wi-Fi', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final s = await service();
    s.updateConnectionType([ConnectivityResult.mobile]);
    expect(s.getCurrentBitrate(), 128);
    s.updateConnectionType([ConnectivityResult.wifi]);
    expect(s.getCurrentBitrate(), 320);
  });
}
