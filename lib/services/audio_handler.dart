import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:rxdart/rxdart.dart';
import 'package:musly/octave/theme/octave_palette.dart';

import 'android_auto_service.dart';

class MuslyAudioHandler extends BaseAudioHandler with SeekHandler {
  final AudioPlayer _player = AudioPlayer(
    handleAudioSessionActivation: false,
    handleInterruptions: false,
    audioLoadConfiguration: const AudioLoadConfiguration(
      // By default a song starts once 2.5 seconds of it are there, which is
      // long on a car's mobile network.
      // It then keeps 50 seconds ahead: a short tunnel, and the next song only
      // at the end of this one. The player still stops at about 13 MB.
      androidLoadControl: AndroidLoadControl(
        minBufferDuration: Duration(minutes: 3),
        maxBufferDuration: Duration(minutes: 3),
        bufferForPlaybackDuration: Duration(milliseconds: 500),
        bufferForPlaybackAfterRebufferDuration: Duration(milliseconds: 2500),
      ),
    ),
  );
  static const _pitchChannel = MethodChannel('com.devid.musly/pitch');

  static const mediaIdRecent = 'AUTO_RECENT';
  static const mediaIdAlbums = 'AUTO_ALBUMS';
  static const mediaIdArtists = 'AUTO_ARTISTS';
  static const mediaIdPlaylists = 'AUTO_PLAYLISTS';
  static const mediaIdFavorites = 'AUTO_FAVORITES';
  static const mediaIdGenres = 'AUTO_GENRES';
  static const mediaIdRadio = 'AUTO_RADIO';
  static const mediaIdDownloads = 'AUTO_DOWNLOADS';
  static const mediaIdQueue = 'AUTO_QUEUE';

  AudioPlayer get player => _player;

  AndroidAutoService? _autoService;

  Future<void> Function()? onPlay;
  Future<void> Function()? onPause;
  Future<void> Function()? onStop;
  Future<void> Function()? onSkipNext;
  Future<void> Function()? onSkipPrevious;
  Future<void> Function(Duration)? onSeekTo;
  void Function(int volumePercent)? onSetRemoteVolume;
  void Function(AudioServiceRepeatMode repeatMode)? onSetRepeatMode;
  void Function(AudioServiceShuffleMode shuffleMode)? onSetShuffleMode;

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    if (onSetRepeatMode != null) {
      onSetRepeatMode!(repeatMode);
    } else {
      switch (repeatMode) {
        case AudioServiceRepeatMode.none:
          await _player.setLoopMode(LoopMode.off);
          break;
        case AudioServiceRepeatMode.one:
          await _player.setLoopMode(LoopMode.one);
          break;
        case AudioServiceRepeatMode.all:
        case AudioServiceRepeatMode.group:
          await _player.setLoopMode(LoopMode.all);
          break;
      }
    }
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    if (onSetShuffleMode != null) {
      onSetShuffleMode!(shuffleMode);
    } else {
      final enabled = shuffleMode != AudioServiceShuffleMode.none;
      await _player.setShuffleModeEnabled(enabled);
    }
  }

  final Map<String, BehaviorSubject<Map<String, dynamic>>> _childrenSubjects = {};

  bool _remotePlayback = false;

  /// Remote volume in percent, matching the UPnP RenderingControl range and
  /// everything this class exposes to callers.
  int _remoteVolume = 50;
  static const _remoteMaxVolume = 100;
  static const _remoteVolumeStep = 5;

  /// Scale the Android VolumeProvider is published on: one unit per 5%.
  ///
  /// Android's MediaSessionRecord answers a hardware volume key by setting
  /// mOptimisticVolume to currentVolume ± 1 and showing that for a second
  /// before the real value arrives. Publishing maxVolume 100 while stepping by
  /// 5 meant the optimistic value advanced by 1 and ours by 5, so the system
  /// volume overlay visibly jumped a second after every press. Matching the
  /// provider scale to the step size makes ±1 exactly one step, so there is
  /// nothing to correct and no jump.
  @visibleForTesting
  static const remoteProviderMax = _remoteMaxVolume ~/ _remoteVolumeStep;

  /// Convert a remote volume percentage to provider units.
  @visibleForTesting
  static int providerUnitsFromPercent(int percent) =>
      (percent / _remoteVolumeStep).round().clamp(0, remoteProviderMax);

  /// Convert provider units back to a remote volume percentage.
  @visibleForTesting
  static int percentFromProviderUnits(int units) =>
      (units * _remoteVolumeStep).clamp(0, _remoteMaxVolume);

  /// Where one hardware key press in [direction] (-1 or +1) takes [percent].
  ///
  /// Steps in provider units rather than adding 5 to the percentage. A renderer
  /// that reports an off-step value such as 33% is shown by the system slider
  /// as 35%; adding 5 would keep it 2% away from what the slider shows on every
  /// later press, whereas this lands it back on the slider's scale.
  @visibleForTesting
  static int adjustedPercent(int percent, int direction) =>
      percentFromProviderUnits(providerUnitsFromPercent(percent) + direction);

  /// [_remoteVolume] expressed in provider units.
  int get _remoteProviderVolume => providerUnitsFromPercent(_remoteVolume);

  StreamSubscription<PlaybackEvent>? _localStateSub;

  /// With [waitForApp], commands wait for [setAutoService]. Android Auto
  /// starts the app in the background and sends them while the player is
  /// still being created: a play was lost and the menu came back empty.
  MuslyAudioHandler({bool waitForApp = false})
      : _appReady = waitForApp ? Completer<void>() : null {
    _localStateSub = _player.playbackEventStream.listen(
      (event) {
        _logFirstSound();
        if (_player.playing) _stopped = false;
        if (_starting &&
            _player.playing &&
            _player.processingState == ProcessingState.ready) {
          _endStart();
        }
        if (_remotePlayback || _recovering || _starting) return;
        playbackState.add(_buildPlaybackState(event));
      },
      // PlayerProvider handles the errors.
      onError: (Object e) => debugPrint('[AudioHandler] player error: $e'),
    );

    if (!kIsWeb && Platform.isAndroid) {
      androidPlaybackInfo.add(LocalAndroidPlaybackInfo());
    }
  }

  bool _recovering = false;

  /// Shows the song as buffering while its stream is brought back. The
  /// player is idle meanwhile; publishing that would end the media service,
  /// which Android does not let an app restart from the background.
  void setRecovering(bool recovering, {Duration? position}) {
    if (_recovering == recovering || _remotePlayback) {
      _recovering = recovering;
      return;
    }
    _recovering = recovering;
    if (recovering) {
      _pushBuffering(position: position);
    } else {
      _pushActualState();
    }
  }

  Stopwatch? _sinceCommand;
  String? _command;
  int _presses = 0;

  /// Times a command until the first sound, for problem reports.
  void _timeCommand(String command) {
    if (_sinceCommand != null) {
      _presses++;
      return;
    }
    _command = command;
    _presses = 1;
    _sinceCommand = Stopwatch()..start();
  }

  void _logFirstSound() {
    final since = _sinceCommand;
    if (since == null ||
        !_player.playing ||
        _player.processingState != ProcessingState.ready) {
      return;
    }
    _sinceCommand = null;
    debugPrint('[Start] $_command: first sound after '
        '${since.elapsedMilliseconds} ms, $_presses press(es)');
  }

  final Completer<void>? _appReady;

  Future<void> _waitForApp() => _appReady?.future ?? Future.value();

  void setAutoService(AndroidAutoService service) {
    _autoService = service;
    if (_appReady?.isCompleted == false) _appReady!.complete();
  }

  bool get isMirroringLocalState => _localStateSub != null;

  Future<void> cancelLocalStateMirror() async {
    await _localStateSub?.cancel();
    _localStateSub = null;
  }

  /// Set until something is asked to play, and by [stop].
  bool _stopped = true;

  /// A song was asked for and is not heard yet.
  bool _starting = false;
  int _startRun = 0;

  /// Runs [command], which starts a song, and shows the song as playing
  /// right away. Android lets a background app start its media service just
  /// after a command from the car, not once the song has loaded, and
  /// Android 17 silences an app that plays without that service.
  Future<void> _start(String name, Future<void> Function() command) async {
    final run = ++_startRun;
    _stopped = false;
    if (!_remotePlayback && !_player.playing) {
      _timeCommand(name);
      _starting = true;
      _pushBuffering();
    }
    try {
      await _waitForApp();
      if (run != _startRun) return;
      await command();
    } catch (e, st) {
      debugPrint('[AudioHandler] $name error: $e\n$st');
    } finally {
      if (run == _startRun) {
        _starting = false;
        _pushActualState();
      }
    }
  }

  void _endStart() {
    _startRun++;
    _starting = false;
  }

  /// Keeps the media service while a song gets ready.
  void markActive() => _stopped = false;

  /// The queue is gone: the media service may end.
  void markStopped() {
    _endStart();
    _stopped = true;
  }

  @override
  Future<void> play() =>
      _start('play', () => onPlay?.call() ?? _player.play());

  Future<void> Function()? onPrepare;

  @override
  Future<void> prepare() async {
    await _waitForApp();
    await onPrepare?.call();
  }

  @override
  Future<void> pause() async {
    final wasStarting = _starting;
    _sinceCommand = null;
    _endStart();
    await _waitForApp();
    await (onPause?.call() ?? _player.pause());
    if (wasStarting) _pushActualState();
  }

  @override
  Future<void> stop() async {
    markStopped();
    await (onStop?.call() ?? _player.stop());
    await super.stop();
  }

  @override
  Future<void> onTaskRemoved() async {
    await stop();
    await super.onTaskRemoved();
  }

  @override
  Future<void> skipToNext() async {
    await _waitForApp();
    await onSkipNext?.call();
  }

  @override
  Future<void> skipToPrevious() async {
    await _waitForApp();
    await onSkipPrevious?.call();
  }

  @override
  Future<void> seek(Duration position) =>
      onSeekTo?.call(position) ?? _player.seek(position);

  @override
  Future<void> click([MediaButton button = MediaButton.media]) async {
    switch (button) {
      case MediaButton.next:
        await skipToNext();
      case MediaButton.previous:
        await skipToPrevious();
      case MediaButton.media:
        // A car's Play key arrives here too, as if it were Play/Pause: while
        // a song starts, pressing it again must not pause the song.
        if (_starting) {
          _timeCommand('media button');
          return;
        }
        if (playbackState.value.playing) {
          await pause();
        } else {
          await play();
        }
    }
  }

  @override
  Future<List<MediaItem>> getChildren(
    String parentMediaId, [
    Map<String, dynamic>? options,
  ]) async {
    await _waitForApp();
    final service = _autoService;
    if (service == null) return const [];
    try {
      return await service.getChildren(parentMediaId, options);
    } catch (e, st) {
      debugPrint('[AudioHandler] getChildren($parentMediaId) error: $e\n$st');
      return const [];
    }
  }

  @override
  ValueStream<Map<String, dynamic>> subscribeToChildren(String parentMediaId) {
    return _childrenSubjects.putIfAbsent(
      parentMediaId,
      () => BehaviorSubject.seeded(<String, dynamic>{}),
    );
  }

  void notifyAutoChildrenChanged([List<String>? parents]) {
    final targets = parents ??
        [
          mediaIdRecent,
          mediaIdAlbums,
          mediaIdArtists,
          mediaIdPlaylists,
          mediaIdFavorites,
          mediaIdGenres,
          mediaIdRadio,
          mediaIdDownloads,
          mediaIdQueue,
        ];
    for (final parent in targets) {
      _childrenSubjects[parent]?.add(<String, dynamic>{});
    }
    _childrenSubjects[AudioService.browsableRootId]?.add(<String, dynamic>{});
  }

  @override
  Future<List<MediaItem>> search(
    String query, [
    Map<String, dynamic>? extras,
  ]) async {
    await _waitForApp();
    final service = _autoService;
    if (service == null) return const [];
    try {
      return await service.search(query);
    } catch (e, st) {
      debugPrint('[AudioHandler] search("$query") error: $e\n$st');
      return const [];
    }
  }

  @override
  Future<void> playFromMediaId(
    String mediaId, [
    Map<String, dynamic>? extras,
  ]) async {
    await _start('playFromMediaId', () async => _autoService?.playFromMediaId(mediaId));
  }

  @override
  Future<void> playFromSearch(
    String query, [
    Map<String, dynamic>? extras,
  ]) async {
    await _start('playFromSearch', () async => _autoService?.playFromSearch(query.trim()));
  }

  void _pushBuffering({Duration? position}) {
    playbackState.add(
      playbackState.value.copyWith(
        processingState: AudioProcessingState.buffering,
        playing: true,
        updatePosition: position ?? playbackState.value.position,
        controls: const [
          MediaControl.skipToPrevious,
          MediaControl.pause,
          MediaControl.skipToNext,
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
          MediaAction.playFromMediaId,
          MediaAction.playFromSearch,
          MediaAction.setShuffleMode,
          MediaAction.setRepeatMode,
        },
        androidCompactActionIndices: const [0, 1, 2],
      ),
    );
  }

  /// Ends the loading state: a song that could not start would otherwise
  /// show as loading for ever.
  void _pushActualState() {
    if (_remotePlayback || _recovering || _starting) return;
    playbackState.add(_buildPlaybackState(_player.playbackEvent));
  }

  void setRemotePlayback({required bool isRemote, int volume = 50}) {
    if (kIsWeb || !Platform.isAndroid) return;
    _remotePlayback = isRemote;
    if (isRemote) {
      _remoteVolume = volume.clamp(0, _remoteMaxVolume);
      androidPlaybackInfo.add(
        RemoteAndroidPlaybackInfo(
          volumeControlType: AndroidVolumeControlType.absolute,
          maxVolume: remoteProviderMax,
          volume: _remoteProviderVolume,
        ),
      );
    } else {
      androidPlaybackInfo.add(LocalAndroidPlaybackInfo());
      playbackState.add(_buildPlaybackState(_player.playbackEvent));
    }
  }

  void updateRemoteVolume(int volume) {
    if (kIsWeb || !Platform.isAndroid || !_remotePlayback) return;
    _remoteVolume = volume.clamp(0, _remoteMaxVolume);
    androidPlaybackInfo.add(
      RemoteAndroidPlaybackInfo(
        volumeControlType: AndroidVolumeControlType.absolute,
        maxVolume: remoteProviderMax,
        volume: _remoteProviderVolume,
      ),
    );
  }

  @override
  Future<void> androidSetRemoteVolume(int volumeIndex) async {
    if (!_remotePlayback) return;
    // volumeIndex arrives in provider units; callers downstream want percent.
    _remoteVolume = percentFromProviderUnits(volumeIndex);
    onSetRemoteVolume?.call(_remoteVolume);
  }

  @override
  Future<void> androidAdjustRemoteVolume(AndroidVolumeDirection direction) async {
    // direction is -1, 0 or +1. Zero is the ADJUST_SAME that Android sends on
    // key-up; acting on it would issue a redundant SetVolume for no change.
    if (!_remotePlayback || direction.index == 0) return;
    _remoteVolume = adjustedPercent(_remoteVolume, direction.index);
    updateRemoteVolume(_remoteVolume);
    onSetRemoteVolume?.call(_remoteVolume);
  }

  void updateNowPlaying({
    required String id,
    required String title,
    String? artist,
    String? album,
    String? artworkUrl,
    Duration? duration,
  }) {
    final artUri = artworkUrl != null && artworkUrl.isNotEmpty ? Uri.tryParse(artworkUrl) : null;
    mediaItem.add(
      MediaItem(
        id: id,
        title: title,
        artist: artist,
        album: album,
        artUri: artUri,
        duration: duration,
      ),
    );
  }

  void clearNowPlaying() {
    mediaItem.add(const MediaItem(id: '', title: ''));
  }

  void updateRemotePlaybackState({
    required bool playing,
    required Duration position,
  }) {
    // Another device plays: its state is the one to show.
    _endStart();
    _sinceCommand = null;
    playbackState.add(
      playbackState.value.copyWith(
        controls: [
          MediaControl.skipToPrevious,
          if (playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
          MediaAction.playFromMediaId,
          MediaAction.playFromSearch,
          MediaAction.setShuffleMode,
          MediaAction.setRepeatMode,
        },
        androidCompactActionIndices: const [0, 1, 2],
        processingState: AudioProcessingState.ready,
        playing: playing,
        updatePosition: position,
      ),
    );
  }

  PlaybackState _buildPlaybackState(PlaybackEvent event) {
    final processingStateMap = {
      ProcessingState.idle: AudioProcessingState.idle,
      ProcessingState.loading: AudioProcessingState.loading,
      ProcessingState.buffering: AudioProcessingState.buffering,
      ProcessingState.ready: AudioProcessingState.ready,
      ProcessingState.completed: AudioProcessingState.completed,
    };

    return PlaybackState(
      controls: [
        MediaControl.skipToPrevious,
        if (_player.playing) MediaControl.pause else MediaControl.play,
        MediaControl.skipToNext,
      ],
      systemActions: const {
        MediaAction.seek,
        MediaAction.seekForward,
        MediaAction.seekBackward,
        MediaAction.playFromMediaId,
        MediaAction.playFromSearch,
        MediaAction.setShuffleMode,
        MediaAction.setRepeatMode,
      },
      androidCompactActionIndices: const [0, 1, 2],
      // Idle ends the media service, and just_audio is idle for a moment
      // each time it loads songs.
      processingState: !_stopped &&
              _player.processingState == ProcessingState.idle
          ? (_player.playing
              ? AudioProcessingState.buffering
              : AudioProcessingState.ready)
          : processingStateMap[_player.processingState] ??
              AudioProcessingState.idle,
      playing: _player.playing,
      updatePosition: _player.position,
      bufferedPosition: _player.bufferedPosition,
      speed: _player.speed,
      queueIndex: event.currentIndex,
      repeatMode: _player.loopMode == LoopMode.one
          ? AudioServiceRepeatMode.one
          : (_player.loopMode == LoopMode.all
              ? AudioServiceRepeatMode.all
              : AudioServiceRepeatMode.none),
      shuffleMode: _player.shuffleModeEnabled
          ? AudioServiceShuffleMode.all
          : AudioServiceShuffleMode.none,
    );
  }

  Future<bool> setPlaybackParameters(double speed, double pitch) async {
    try {
      final result = await _pitchChannel.invokeMethod('setPlaybackParameters', {
        'speed': speed,
        'pitch': pitch,
      });
      final success = (result?['success'] as bool?) ?? false;
      return success;
    } catch (e) {
      debugPrint('[AudioHandler] PitchPlugin error: $e');
      return false;
    }
  }

  @override
  Future<void> customAction(String name, [Map<String, dynamic>? extras]) async {
    if (name == 'dispose') {
      await cancelLocalStateMirror();
      for (final sub in _childrenSubjects.values) {
        await sub.close();
      }
      _childrenSubjects.clear();
      await _player.dispose();
    }
  }
}

Future<MuslyAudioHandler> initAudioService() async {
  if (!kIsWeb && (Platform.isIOS || Platform.isAndroid || Platform.isMacOS)) {
    return AudioService.init(
      builder: () => MuslyAudioHandler(waitForApp: true),
      config: AudioServiceConfig(
        androidNotificationChannelId: 'com.devid.musly.channel.audio',
        androidNotificationChannelName: 'Octave',
        androidNotificationOngoing: false,
        androidStopForegroundOnPause: false,
        androidNotificationIcon: 'mipmap/ic_launcher',
        notificationColor: OctavePalette.octaveSeed,
        preloadArtwork: true,
        androidBrowsableRootExtras: {
          'android.media.browse.SEARCH_SUPPORTED': true,
          'android.media.browse.CONTENT_STYLE_SUPPORTED': true,
          'android.media.browse.CONTENT_STYLE_BROWSABLE_HINT': 1,
          'android.media.browse.CONTENT_STYLE_PLAYABLE_HINT': 1,
        },
      ),
    );
  }

  return MuslyAudioHandler();
}
