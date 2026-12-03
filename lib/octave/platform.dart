import 'package:flutter/foundation.dart';

/// Whether this device can be on mobile data: phones and tablets only.
/// A computer is always treated as on Wi-Fi, so mobile-data settings are
/// hidden there. Follows [debugDefaultTargetPlatformOverride] in tests.
bool get hasMobileData =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);
