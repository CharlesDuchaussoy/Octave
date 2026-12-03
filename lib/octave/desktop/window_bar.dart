import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../theme/octave_colors.dart';

/// True while the system title bar of the window is hidden (a display
/// setting). Set at startup and when the setting changes.
final ValueNotifier<bool> windowTitleBarHidden = ValueNotifier<bool>(false);

/// Whether Octave must draw its own bar to move, minimize, maximize and
/// close the window. With the system bar hidden, Windows and Linux left no
/// way to do it with the mouse. macOS keeps its own buttons.
bool needsOwnWindowBar(bool titleBarHidden) =>
    titleBarHidden &&
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux);

/// A thin bar at the top of the window, drawn only when [needsOwnWindowBar]:
/// drag it to move the window, double-click it to maximize, and use its
/// buttons to minimize, maximize or close.
class OctaveWindowBar extends StatelessWidget {
  const OctaveWindowBar({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: windowTitleBarHidden,
      builder: (context, hidden, _) {
        if (!needsOwnWindowBar(hidden)) return const SizedBox.shrink();
        return SizedBox(
          height: kWindowCaptionHeight,
          child: WindowCaption(
            brightness: Theme.of(context).brightness,
            backgroundColor: context.octave.background,
          ),
        );
      },
    );
  }
}
