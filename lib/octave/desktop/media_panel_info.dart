/// What to send to the Windows media flyout (SMTC). It was sent title and
/// cover at each position tick, every second, so the flyout reloaded its
/// cover; and a cached cover file does not show there, only a web address.
class MediaPanelInfo {
  String? _lastKey;

  /// The cover Windows can load: a web address, never a file.
  static String? thumbnail(String? artworkUrl) =>
      artworkUrl != null && artworkUrl.startsWith(RegExp(r'https?://'))
          ? artworkUrl
          : null;

  /// True when [songId] with [thumbnail] differs from what was last sent.
  /// Remembers it, so the next identical call returns false.
  bool changed(String songId, String? thumbnail) {
    final key = '$songId|$thumbnail';
    if (key == _lastKey) return false;
    _lastKey = key;
    return true;
  }
}
