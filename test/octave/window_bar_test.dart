import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musly/octave/desktop/window_bar.dart';

void main() {
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    windowTitleBarHidden.value = false;
  });

  test('Octave draws its own bar only on Windows and Linux, when hidden', () {
    for (final platform in TargetPlatform.values) {
      debugDefaultTargetPlatformOverride = platform;
      final expected = platform == TargetPlatform.windows ||
          platform == TargetPlatform.linux;
      expect(needsOwnWindowBar(true), expected, reason: platform.name);
      expect(needsOwnWindowBar(false), isFalse, reason: platform.name);
    }
  });

  testWidgets('the bar takes no room while the system bar is shown',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await tester.pumpWidget(const MaterialApp(
        home: Column(children: [OctaveWindowBar()])));
    expect(tester.getSize(find.byType(OctaveWindowBar)).height, 0);
    debugDefaultTargetPlatformOverride = null;
  });
}
