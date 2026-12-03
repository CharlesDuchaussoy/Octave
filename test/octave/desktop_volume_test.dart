import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musly/widgets/now_playing/volume_slider.dart';

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('on a phone the slider moves the phone volume', () {
    for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
      debugDefaultTargetPlatformOverride = platform;
      expect(sliderMovesSystemVolume, isTrue, reason: platform.name);
    }
  });

  test('on a computer the slider moves only the volume of the app', () {
    for (final platform in [
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.macOS,
    ]) {
      debugDefaultTargetPlatformOverride = platform;
      expect(sliderMovesSystemVolume, isFalse, reason: platform.name);
    }
  });
}
