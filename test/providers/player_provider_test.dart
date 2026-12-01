import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musly/models/song.dart';
import 'package:musly/providers/player_provider.dart';
import 'package:musly/services/subsonic_service.dart';
import 'package:musly/services/storage_service.dart';
import 'package:musly/services/cast_service.dart';
import 'package:musly/services/upnp_service.dart';
import 'package:musly/services/audio_handler.dart';
import 'package:musly/services/jukebox_service.dart';
import 'package:musly/services/transcoding_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../test_helpers.dart';
import '../bootstrap.dart';

void main() {
  initializeTestEnvironment();
  group('PlayerProvider', () {
    late SubsonicService subsonicService;
    late PlayerProvider playerProvider;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      subsonicService = SubsonicService();
      playerProvider = PlayerProvider(
        subsonicService,
        StorageService(),
        FakeCastService(),
        UpnpService(),
        MuslyAudioHandler(),
        JukeboxService(),
        TranscodingService(),
      );
    });

    tearDown(() {
      playerProvider.dispose();
    });

    test('play during startup waits for the queue and the server', () async {
      SharedPreferences.setMockInitialValues({
        'persistent_queue': '[{"id":"a","title":"A"},{"id":"b","title":"B"}]',
        'persistent_queue_index': 1,
        'persistent_queue_song_id': 'b',
      });
      final server = _RecordingSubsonic();
      final configured = Completer<void>();
      server.startup = configured.future;
      final player = PlayerProvider(
        server,
        StorageService(),
        FakeCastService(),
        UpnpService(),
        MuslyAudioHandler(),
        JukeboxService(),
        TranscodingService(),
      );
      addTearDown(player.dispose);

      final played = player.play();
      await until(() => player.currentSong?.id == 'b');
      expect(server.streamed, isEmpty);

      configured.complete();
      await until(() => server.streamed.length == 2);
      expect(server.streamed, ['a', 'b']);
      await played;
    });

    test('a stream that fails is loaded again where it stopped', () async {
      SharedPreferences.setMockInitialValues({
        'persistent_queue': '[{"id":"a","title":"A"},{"id":"b","title":"B"}]',
        'persistent_queue_index': 1,
        'persistent_queue_song_id': 'b',
        'persistent_queue_position_ms': 90000,
      });
      final audio = _FakeAudioPlugin()..failures = 1;
      audio.install();
      final handler = MuslyAudioHandler();
      final player = PlayerProvider(
        _ReachableSubsonic(),
        StorageService(),
        FakeCastService(),
        UpnpService(),
        handler,
        JukeboxService(),
        TranscodingService(),
      );
      addTearDown(() async {
        // just_audio does not support dispose during its stop.
        await player.stop();
        player.dispose();
      });
      await until(() => player.currentSong != null);

      await player.play();
      expect(audio.loads.length, 1);
      expect(player.isPlaying, isTrue);
      expect(handler.playbackState.value.processingState,
          AudioProcessingState.buffering,
          reason: 'an idle state would end the media service');

      await until(() => audio.plays == 1);
      expect(audio.loads.length, 2);
      expect(audio.loads.last['initialIndex'], 1);
      expect(audio.loads.last['initialPosition'], 90000000);
      expect(player.isPlaying, isTrue);
      expect(player.isLoading, isFalse);
      expect(player.currentSong?.id, 'b');
    });

    test('pressing Play again does not load the song again', () async {
      SharedPreferences.setMockInitialValues({
        'persistent_queue': '[{"id":"a","title":"A"}]',
        'persistent_queue_index': 0,
        'persistent_queue_song_id': 'a',
      });
      final audio = _FakeAudioPlugin()..install();
      final server = _ReachableSubsonic();
      final configured = Completer<void>();
      server.startup = configured.future;
      final player = PlayerProvider(
        server,
        StorageService(),
        FakeCastService(),
        UpnpService(),
        MuslyAudioHandler(),
        JukeboxService(),
        TranscodingService(),
      );
      addTearDown(() async {
        await player.stop();
        player.dispose();
      });
      await until(() => player.currentSong != null);

      final presses = [player.play(), player.play(), player.play()];
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(player.isPlaying, isTrue);
      configured.complete();
      await Future.wait(presses);

      expect(audio.loads.length, 1);
      expect(player.isPlaying, isTrue);
    });

    test('a pause while the song loads keeps it paused', () async {
      SharedPreferences.setMockInitialValues({
        'persistent_queue': '[{"id":"a","title":"A"}]',
        'persistent_queue_index': 0,
        'persistent_queue_song_id': 'a',
      });
      final audio = _FakeAudioPlugin()..install();
      final server = _ReachableSubsonic();
      final configured = Completer<void>();
      server.startup = configured.future;
      final player = PlayerProvider(
        server,
        StorageService(),
        FakeCastService(),
        UpnpService(),
        MuslyAudioHandler(),
        JukeboxService(),
        TranscodingService(),
      );
      addTearDown(() async {
        await player.stop();
        player.dispose();
      });
      await until(() => player.currentSong != null);

      final pressed = player.play();
      await Future<void>.delayed(Duration.zero);
      await player.pause();
      configured.complete();
      await pressed;

      expect(audio.plays, 0);
      expect(player.isPlaying, isFalse);
    });

    test('a song made ready in the car starts without loading again',
        () async {
      SharedPreferences.setMockInitialValues({
        'persistent_queue': '[{"id":"a","title":"A"}]',
        'persistent_queue_index': 0,
        'persistent_queue_song_id': 'a',
      });
      final audio = _FakeAudioPlugin()..install();
      final player = PlayerProvider(
        _ReachableSubsonic(),
        StorageService(),
        FakeCastService(),
        UpnpService(),
        MuslyAudioHandler(),
        JukeboxService(),
        TranscodingService(),
      );
      addTearDown(() async {
        await player.stop();
        player.dispose();
      });

      await player.preparePlayback();
      expect(audio.loads.length, 1);
      expect(audio.plays, 0);
      expect(player.isPlaying, isFalse);

      await player.play();
      await until(() => audio.plays == 1);
      expect(audio.loads.length, 1);
    });

    test('a car that connects over Bluetooth gets the song ready', () async {
      SharedPreferences.setMockInitialValues({
        'persistent_queue': '[{"id":"a","title":"A"}]',
        'persistent_queue_index': 0,
        'persistent_queue_song_id': 'a',
      });
      final audio = _FakeAudioPlugin()..install();
      final player = PlayerProvider(
        _ReachableSubsonic(),
        StorageService(),
        FakeCastService(),
        UpnpService(),
        MuslyAudioHandler(),
        JukeboxService(),
        TranscodingService(),
      );
      addTearDown(() async {
        await player.stop();
        player.dispose();
      });
      await until(() => player.currentSong != null);
      AudioDevice device(AudioDeviceType type, {bool isOutput = true}) =>
          AudioDevice(
            id: '1',
            name: 'Car',
            isInput: !isOutput,
            isOutput: isOutput,
            type: type,
          );

      player.onAudioDevicesAdded({
        device(AudioDeviceType.builtInSpeaker),
        device(AudioDeviceType.bluetoothSco, isOutput: false),
      });
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(audio.loads, isEmpty, reason: 'the phone itself');

      player.onAudioDevicesAdded({device(AudioDeviceType.bluetoothA2dp)});
      await until(() => audio.loads.length == 1);
      expect(audio.plays, 0, reason: 'ready, but not played by itself');
      expect(player.isPlaying, isFalse);

      await player.play();
      await until(() => audio.plays == 1);
      expect(audio.loads.length, 1);
    });

    test('a song loaded at the home address loads again after leaving',
        () async {
      SharedPreferences.setMockInitialValues({
        'persistent_queue': '[{"id":"a","title":"A"}]',
        'persistent_queue_index': 0,
        'persistent_queue_song_id': 'a',
      });
      final audio = _FakeAudioPlugin()..install();
      final server = _ReachableSubsonic();
      final player = PlayerProvider(
        server,
        StorageService(),
        FakeCastService(),
        UpnpService(),
        MuslyAudioHandler(),
        JukeboxService(),
        TranscodingService(),
      );
      addTearDown(() async {
        await player.stop();
        player.dispose();
      });
      await player.preparePlayback();
      expect(audio.loads.length, 1);

      server.onAddressChanged!();
      await player.play();
      await until(() => audio.plays == 1);
      expect(audio.loads.length, 2);
    });

    test('the duration of the server wins over the guess of the player',
        () async {
      final audio = _FakeAudioPlugin()..install();
      final player = PlayerProvider(
        _ReachableSubsonic(),
        StorageService(),
        FakeCastService(),
        UpnpService(),
        MuslyAudioHandler(),
        JukeboxService(),
        TranscodingService(),
      );
      addTearDown(() async {
        await player.stop();
        player.dispose();
      });
      final shown = <Duration>[];

      // The fake player says 200 seconds.
      final song = Song(id: 'a', title: 'A', duration: 240);
      player.addListener(() {
        if (player.currentSong != null) shown.add(player.duration);
      });
      await player.playSong(song, playlist: [song]);
      await until(() => audio.plays == 1);

      expect(player.duration, const Duration(seconds: 240));
      expect(shown.skip(1), everyElement(const Duration(seconds: 240)));
    });

    test('a duration the server does not know comes from the player',
        () async {
      final audio = _FakeAudioPlugin()..install();
      final player = PlayerProvider(
        _ReachableSubsonic(),
        StorageService(),
        FakeCastService(),
        UpnpService(),
        MuslyAudioHandler(),
        JukeboxService(),
        TranscodingService(),
      );
      addTearDown(() async {
        await player.stop();
        player.dispose();
      });

      final song = Song(id: 'a', title: 'A');
      await player.playSong(song, playlist: [song]);
      await until(() => audio.plays == 1);

      expect(player.duration, const Duration(seconds: 200));
    });

    group('shuffle', () {
      final songs = [
        for (var i = 0; i < 30; i++) Song(id: 's$i', title: 'S$i'),
      ];
      late _FakeAudioPlugin audio;
      late PlayerProvider player;

      setUp(() async {
        audio = _FakeAudioPlugin()..install();
        player = PlayerProvider(
          _ReachableSubsonic(),
          StorageService(),
          FakeCastService(),
          UpnpService(),
          MuslyAudioHandler(),
          JukeboxService(),
          TranscodingService(),
        );
        // The saved mode is read when the player starts.
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });

      tearDown(() async {
        // The saved mode outlives a test.
        player.toggleShuffle(forceValue: false);
        await player.stop();
        player.dispose();
      });

      List<String> order() => player.queue.map((s) => s.id).toList();

      test('starts with the chosen song, the others in another order',
          () async {
        player.toggleShuffle(forceValue: true);
        await player.playSong(songs[7], playlist: songs, startIndex: 7);
        await until(() => audio.plays == 1 && audio.ready);

        expect(player.currentIndex, 0);
        expect(player.currentSong?.id, 's7');
        expect(order().first, 's7');
        expect(order(), unorderedEquals(songs.map((s) => s.id)));
        expect(order().skip(1), isNot(orderedEquals(
            songs.map((s) => s.id).where((id) => id != 's7'))));
      });

      test('Next plays the next song of the queue', () async {
        player.toggleShuffle(forceValue: true);
        await player.playSong(songs[7], playlist: songs, startIndex: 7);
        await until(() => audio.plays == 1 && audio.ready);

        await player.skipNext();
        expect(audio.seeks.last['index'], 1);
      });

      test('a queue that is resumed keeps its order', () async {
        player.toggleShuffle(forceValue: true);
        await player.playSong(songs[7],
            playlist: songs,
            startIndex: 7,
            initialPosition: const Duration(seconds: 30));
        await until(() => audio.plays == 1 && audio.ready);

        expect(player.currentIndex, 7);
        expect(order(), songs.map((s) => s.id));
      });

      test('turned on during a song, it does not load that song again',
          () async {
        player.toggleShuffle(forceValue: false);
        await player.playSong(songs[7], playlist: songs, startIndex: 7);
        await until(() => audio.plays == 1 && audio.ready);

        player.toggleShuffle(forceValue: true);
        await until(() => audio.added.isNotEmpty);

        expect(audio.loads.length, 1);
        expect(order().first, 's7');
        expect(player.currentIndex, 0);
        // The player has the queue on screen, around the song it plays.
        expect(audio.removed, [
          [8, 30],
          [0, 7]
        ]);
        expect(audio.added, [1, order().skip(1).toList()]);
      });
    });

    test('a pause ends the attempts to bring a stream back', () async {
      SharedPreferences.setMockInitialValues({
        'persistent_queue': '[{"id":"a","title":"A"}]',
        'persistent_queue_index': 0,
        'persistent_queue_song_id': 'a',
      });
      final audio = _FakeAudioPlugin()..failures = 1;
      audio.install();
      final player = PlayerProvider(
        _ReachableSubsonic(),
        StorageService(),
        FakeCastService(),
        UpnpService(),
        MuslyAudioHandler(),
        JukeboxService(),
        TranscodingService(),
      );
      addTearDown(() async {
        // just_audio does not support dispose during its stop.
        await player.stop();
        player.dispose();
      });
      await until(() => player.currentSong != null);

      await player.play();
      await player.pause();
      await Future<void>.delayed(const Duration(milliseconds: 900));
      expect(audio.loads.length, 1);
      expect(player.isPlaying, isFalse);

      unawaited(player.play());
      await until(() => audio.plays == 1);
      expect(audio.loads.length, 2, reason: 'Play loads the song again');
    });

    test('should initialize with empty queue', () {
      expect(playerProvider.queue, isEmpty);
      expect(playerProvider.currentIndex, -1);
      expect(playerProvider.isPlaying, false);
      expect(playerProvider.currentSong, isNull);
    });

    test('should toggle shuffle mode', () {
      expect(playerProvider.shuffleEnabled, false);

      playerProvider.toggleShuffle();
      expect(playerProvider.shuffleEnabled, true);

      playerProvider.toggleShuffle();
      expect(playerProvider.shuffleEnabled, false);
    });

    test('should cycle through repeat modes', () {
      expect(playerProvider.repeatMode, RepeatMode.off);

      playerProvider.toggleRepeat();
      expect(playerProvider.repeatMode, RepeatMode.all);

      playerProvider.toggleRepeat();
      expect(playerProvider.repeatMode, RepeatMode.one);

      playerProvider.toggleRepeat();
      expect(playerProvider.repeatMode, RepeatMode.off);
    });

    test('should add songs to queue', () {
      final song1 = Song(id: '1', title: 'Song 1');
      final song2 = Song(id: '2', title: 'Song 2');

      playerProvider.addToQueue(song1);
      expect(playerProvider.queue.length, 1);

      playerProvider.addToQueue(song2);
      expect(playerProvider.queue.length, 2);
      expect(playerProvider.queue[1].id, '2');
    });

    test('should clear queue', () {
      final song1 = Song(id: '1', title: 'Song 1');
      final song2 = Song(id: '2', title: 'Song 2');

      playerProvider.addToQueue(song1);
      playerProvider.addToQueue(song2);
      expect(playerProvider.queue.length, 2);

      playerProvider.clearQueue();
      expect(playerProvider.queue, isEmpty);
      expect(playerProvider.currentIndex, -1);
    });

    test('should check if has next/previous', () {
      final songs = [
        Song(id: '1', title: 'Song 1'),
        Song(id: '2', title: 'Song 2'),
        Song(id: '3', title: 'Song 3'),
      ];

      expect(playerProvider.hasNext, false);
      expect(playerProvider.hasPrevious, false);

      for (var song in songs) {
        playerProvider.addToQueue(song);
      }
    });

    test('should handle Cast connection and disconnection transitions cleanly', () async {
      final fakeCast = FakeCastService();
      final player = PlayerProvider(
        subsonicService,
        StorageService(),
        fakeCast,
        UpnpService(),
        MuslyAudioHandler(),
        JukeboxService(),
        TranscodingService(),
      );

      final song = Song(id: 'cast_1', title: 'Cast Track', artist: 'Artist');
      player.addToQueue(song);

      expect(player.isRemotePlayback, false);

      // Connect to Cast
      fakeCast.setMockConnected(true);
      await Future.delayed(const Duration(milliseconds: 10));

      expect(player.isRemotePlayback, true);

      // Multiple ticks while connected must NOT reset remote playback or loop
      fakeCast.setMockMediaState(CastMediaState(
        isPlaying: true,
        position: const Duration(seconds: 15),
        duration: const Duration(seconds: 180),
      ));
      await Future.delayed(const Duration(milliseconds: 10));

      expect(player.isRemotePlayback, true);
      expect(player.isPlaying, true);

      // Disconnect
      fakeCast.setMockConnected(false);
      await Future.delayed(const Duration(milliseconds: 10));

      expect(player.isRemotePlayback, false);
      expect(player.isPlaying, false);

      player.dispose();
    });
  });
}

/// Waits for [condition], for a few seconds at most.
Future<void> until(bool Function() condition) async {
  final waited = Stopwatch()..start();
  while (!condition() && waited.elapsed < const Duration(seconds: 5)) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(condition(), isTrue, reason: 'waited in vain');
}

class _ReachableSubsonic extends SubsonicService {
  @override
  String getStreamUrl(String songId, {int? maxBitRate, String? format}) =>
      'http://localhost/$songId';

  @override
  Future<PingResult> pingWithError() async => PingResult(success: true);
}

/// Answers as the Android audio plugin, failing its first [failures] loads.
class _FakeAudioPlugin {
  int failures = 0;
  final loads = <Map<dynamic, dynamic>>[];
  int plays = 0;

  /// Whether the app was told that the song is loaded.
  bool ready = false;
  final seeks = <Map<dynamic, dynamic>>[];
  final removed = <List<int>>[];
  final added = <Object>[];

  TestDefaultBinaryMessenger get _messenger =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  void _handle(String name, Future<Object?> Function(MethodCall) handler) {
    _messenger.setMockMethodCallHandler(MethodChannel(name), handler);
  }

  void install() {
    _handle('com.ryanheise.audio_session', (_) async => null);
    _handle('com.ryanheise.android_audio_manager', (call) async => true);
    _handle('com.ryanheise.just_audio.methods', (call) async {
      if (call.method == 'init') {
        final id = (call.arguments as Map)['id'] as String;
        for (final events in ['events', 'data']) {
          _handle('com.ryanheise.just_audio.$events.$id', (_) async => null);
        }
        _handle('com.ryanheise.just_audio.methods.$id', (call) async {
          if (call.method == 'load') {
            loads.add(call.arguments as Map);
            if (loads.length <= failures) {
              throw PlatformException(code: '0', message: 'Source error');
            }
            unawaited(Future(() => _ready(id, call.arguments as Map)));
            return {'duration': 200000000};
          }
          if (call.method == 'play') plays++;
          final arguments = call.arguments;
          if (call.method == 'seek') seeks.add(arguments as Map);
          if (call.method == 'concatenatingRemoveRange') {
            removed.add([
              arguments['startIndex'] as int,
              arguments['endIndex'] as int,
            ]);
          }
          if (call.method == 'concatenatingInsertAll') {
            added.addAll([
              arguments['index'] as int,
              [
                for (final child in arguments['children'] as List)
                  Uri.parse(child['uri'] as String).pathSegments.last,
              ],
            ]);
          }
          return <dynamic, dynamic>{};
        });
      }
      return <dynamic, dynamic>{};
    });
  }

  /// Tells the app that the song is loaded.
  Future<void> _ready(String id, Map<dynamic, dynamic> load) =>
      _messenger.handlePlatformMessage(
        'com.ryanheise.just_audio.events.$id',
        const StandardMethodCodec().encodeSuccessEnvelope({
          'processingState': 3,
          'updateTime': DateTime.now().millisecondsSinceEpoch,
          'updatePosition': load['initialPosition'] ?? 0,
          'bufferedPosition': 0,
          'duration': 200000000,
          'currentIndex': load['initialIndex'],
        }),
        (_) => ready = true,
      );
}

class _RecordingSubsonic extends SubsonicService {
  final streamed = <String>[];

  @override
  String getStreamUrl(String songId, {int? maxBitRate, String? format}) {
    streamed.add(songId);
    // Tests have no audio plugin to load an address with.
    throw Exception('no audio plugin');
  }
}
