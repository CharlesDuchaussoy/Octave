import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../models/song.dart';

/// Songs kept on an Android phone while they are streamed: see
/// third_party/just_audio/OCTAVE.md.
class SongCache {
  SongCache._();

  static const _channel = MethodChannel('com.ryanheise.just_audio.methods');

  /// The folder, in the temporary files of the app, where the songs are.
  static const folder = 'octave_songs';

  static bool get available =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// [url] marked so that the player keeps the song.
  ///
  /// [account] tells servers and accounts apart. A song outside the library
  /// is not kept: its file can change under the same id. The quality and the
  /// size are part of the key, so that two files are never mixed.
  static String mark(
    String url, {
    required Song song,
    required String? account,
    int? bitRate,
    String? format,
  }) {
    if (!available || account == null || song.isExternal || song.isLocal) {
      return url;
    }
    final key = [account, song.id, song.size, bitRate, format].join('\n');
    return '$url#octave-cache=${sha1.convert(utf8.encode(key))}';
  }

  static Future<void> clear() async {
    if (!available) return;
    try {
      await _channel.invokeMethod<void>('octaveCacheClear');
    } catch (e) {
      debugPrint('[SongCache] not cleared: $e');
    }
  }
}
