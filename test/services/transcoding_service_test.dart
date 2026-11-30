import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musly/services/transcoding_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../bootstrap.dart';

void main() {
  initializeTestEnvironment();

  Future<TranscodingService> load(
    Map<String, Object> prefs, {
    String network = 'mobile',
  }) async {
    SharedPreferences.setMockInitialValues(prefs);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity'),
      (call) async => call.method == 'check' ? [network] : null,
    );
    final service = TranscodingService();
    await service.ready;
    return service;
  }

  Map<String, Object> smart({
    required int wifi,
    required int mobile,
    String format = 'mp3',
  }) =>
      {
        'transcoding_enabled': true,
        'transcoding_smart_enabled': true,
        'transcoding_wifi_bitrate': wifi,
        'transcoding_mobile_bitrate': mobile,
        'transcoding_format': format,
      };

  test('settings and network are known once ready', () async {
    final service = await load(smart(wifi: 0, mobile: 192));

    expect(service.streamBitRate, 192);
    expect(service.streamFormat, 'mp3');
  });

  test('original quality asks for no conversion', () async {
    final service =
        await load(smart(wifi: 0, mobile: 192), network: 'wifi');

    expect(service.streamBitRate, isNull);
    expect(service.streamFormat, isNull,
        reason: 'a format alone makes the server convert the song');
  });

  test('a cable counts as Wi-Fi', () async {
    final service =
        await load(smart(wifi: 0, mobile: 192), network: 'ethernet');

    expect(service.streamBitRate, isNull);
  });

  test('nothing is converted when the setting is off', () async {
    final service = await load({'transcoding_wifi_bitrate': 128});

    expect(service.streamBitRate, isNull);
    expect(service.streamFormat, isNull);
  });

  // ExoPlayer reads the end of an Ogg file before it plays it, which
  // downloads the whole song while the server converts it.
  test('a saved Opus choice becomes MP3', () async {
    final service =
        await load(smart(wifi: 128, mobile: 128, format: 'opus'));

    expect(service.format, 'mp3');
    expect(service.streamFormat, 'mp3');
    expect(TranscodeFormat.options, isNot(contains('opus')));
  });

  test('a bitrate with the original format still names a format', () async {
    final service =
        await load(smart(wifi: 128, mobile: 128, format: 'raw'));

    expect(service.streamFormat, 'mp3',
        reason: 'the server would otherwise pick Opus');
  });
}
