import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../octave/platform.dart';

class TranscodeBitrate {
  static const int original = 0;
  static const int kbps64 = 64;
  static const int kbps128 = 128;
  static const int kbps192 = 192;
  static const int kbps256 = 256;
  static const int kbps320 = 320;

  static const List<int> options = [
    original,
    kbps64,
    kbps128,
    kbps192,
    kbps256,
    kbps320,
  ];

  static String getLabel(int bitrate) {
    if (bitrate == original) return 'Original (No Transcoding)';
    return '$bitrate kbps';
  }
}

class TranscodeFormat {
  static const String original = 'raw';
  static const String mp3 = 'mp3';
  static const String opus = 'opus';
  static const String aac = 'aac';

  /// Opus is not offered: ExoPlayer reads the end of an Ogg file before it
  /// plays it. While the server converts the song it cannot jump there, so
  /// the phone downloaded the whole song before the first sound.
  static const List<String> options = [original, mp3, aac];

  static String getLabel(String format) {
    switch (format) {
      case original:
        return 'Original';
      case mp3:
        return 'MP3';
      case opus:
        return 'Opus';
      case aac:
        return 'AAC';
      default:
        return format.toUpperCase();
    }
  }
}

enum ConnectionType { wifi, mobile }

class TranscodingService extends ChangeNotifier {
  static const String _wifiBitrateKey = 'transcoding_wifi_bitrate';
  static const String _mobileBitrateKey = 'transcoding_mobile_bitrate';
  static const String _formatKey = 'transcoding_format';
  static const String _enabledKey = 'transcoding_enabled';
  static const String _connectionTypeKey = 'transcoding_connection_type';
  static const String _smartEnabledKey = 'transcoding_smart_enabled';

  int _wifiBitrate = TranscodeBitrate.original;
  int _mobileBitrate = TranscodeBitrate.kbps192;
  String _format = TranscodeFormat.mp3;
  bool _enabled = false;
  bool _smartEnabled = false;
  ConnectionType _currentConnectionType = ConnectionType.wifi;

  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;

  int get wifiBitrate => _wifiBitrate;
  int get mobileBitrate => _mobileBitrate;
  int get currentBitRate => _smartEnabled
      ? (_currentConnectionType == ConnectionType.wifi
          ? _wifiBitrate
          : _mobileBitrate)
      : _wifiBitrate;
  String get format => _format;

  /// Bitrate to ask the server for, or null for the original file.
  int? get streamBitRate =>
      _enabled && currentBitRate != TranscodeBitrate.original
          ? currentBitRate
          : null;

  /// Format to ask the server for, or null for the original file. Always
  /// named with a bitrate: the server would otherwise pick Opus.
  String? get streamFormat {
    if (streamBitRate == null) return null;
    return _format == TranscodeFormat.original ? TranscodeFormat.mp3 : _format;
  }

  bool get enabled => _enabled;
  bool get smartEnabled => _smartEnabled;
  ConnectionType get currentConnectionType => _currentConnectionType;

  /// Completes once the saved settings and the network are known. Before
  /// that, a song would stream in its original quality, even on mobile data.
  late final Future<void> ready;

  TranscodingService() {
    ready = _loadSettings().catchError((Object e) {
      debugPrint('[Transcoding] settings not loaded: $e');
    });
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    _wifiBitrate = prefs.getInt(_wifiBitrateKey) ?? TranscodeBitrate.original;
    _mobileBitrate =
        prefs.getInt(_mobileBitrateKey) ?? TranscodeBitrate.kbps192;
    _format = prefs.getString(_formatKey) ?? TranscodeFormat.mp3;
    if (_format == TranscodeFormat.opus) _format = TranscodeFormat.mp3;
    _enabled = prefs.getBool(_enabledKey) ?? false;
    _smartEnabled = prefs.getBool(_smartEnabledKey) ?? false;
    final connectionIndex = prefs.getInt(_connectionTypeKey) ?? 0;
    _currentConnectionType = hasMobileData
        ? ConnectionType.values[connectionIndex]
        : ConnectionType.wifi;

    if (_smartEnabled) {
      await _initConnectivityWatcher();
    }

    notifyListeners();
  }

  Future<void> _initConnectivityWatcher() async {
    final result = await Connectivity().checkConnectivity();
    updateConnectionType(result);

    _connectivitySub?.cancel();
    _connectivitySub =
        Connectivity().onConnectivityChanged.listen(updateConnectionType);
  }

  @visibleForTesting
  void updateConnectionType(List<ConnectivityResult> results) {
    // A computer is never on mobile data, whatever its network (cable, VPN,
    // none reported).
    final newType = !hasMobileData ||
            results.contains(ConnectivityResult.wifi) ||
            results.contains(ConnectivityResult.ethernet)
        ? ConnectionType.wifi
        : ConnectionType.mobile;

    if (newType != _currentConnectionType) {
      _currentConnectionType = newType;
      debugPrint(
        '[Transcoding] Network changed → ${newType.name} '
        '(bitrate: ${getCurrentBitrate() ?? "original"})',
      );
      notifyListeners();
    }
  }

  void _stopConnectivityWatcher() {
    _connectivitySub?.cancel();
    _connectivitySub = null;
  }

  Future<void> setEnabled(bool value) async {
    _enabled = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_enabledKey, value);
    notifyListeners();
  }

  Future<void> setSmartEnabled(bool value) async {
    _smartEnabled = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_smartEnabledKey, value);
    if (value) {
      await _initConnectivityWatcher();
    } else {
      _stopConnectivityWatcher();
    }
    notifyListeners();
  }

  Future<void> setWifiBitrate(int bitrate) async {
    _wifiBitrate = bitrate;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_wifiBitrateKey, bitrate);
    notifyListeners();
  }

  Future<void> setMobileBitrate(int bitrate) async {
    _mobileBitrate = bitrate;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_mobileBitrateKey, bitrate);
    notifyListeners();
  }

  Future<void> setFormat(String format) async {
    _format = format;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_formatKey, format);
    notifyListeners();
  }

  Future<void> setConnectionType(ConnectionType type) async {
    _currentConnectionType = type;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_connectionTypeKey, type.index);
    notifyListeners();
  }

  int? getCurrentBitrate() {
    if (!_enabled) return null;
    final bitrate = _currentConnectionType == ConnectionType.wifi
        ? _wifiBitrate
        : _mobileBitrate;
    return bitrate == TranscodeBitrate.original ? null : bitrate;
  }

  String? getCurrentFormat() {
    if (!_enabled) return null;
    return _format == TranscodeFormat.original ? null : _format;
  }

  @override
  void dispose() {
    _stopConnectivityWatcher();
    super.dispose();
  }
}
