// Plays songs on a real Windows machine, the way the app does: a queue in a
// ConcatenatingAudioSource, streamed over HTTP like Navidrome does.
//
// flutter test integration_test/windows_playback_test.dart -d windows
//   --dart-define=BACKEND=media_kit|windows --dart-define=SONGS=<folder>
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';

const _backend = String.fromEnvironment('BACKEND', defaultValue: 'media_kit');
const _songs = String.fromEnvironment('SONGS');

/// Serves the songs. `/file/` is an original file, with ranges. `/live/` is a
/// conversion in progress: 200 with the whole song, and an estimated length.
Future<HttpServer> _serve() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    final live = request.uri.pathSegments.first == 'live';
    final name = request.uri.pathSegments.last;
    final bytes = await File('$_songs${Platform.pathSeparator}$name')
        .readAsBytes();
    final response = request.response;
    response.bufferOutput = false;
    response.headers.contentType = switch (name.split('.').last) {
      'mp3' => ContentType('audio', 'mpeg'),
      'flac' => ContentType('audio', 'flac'),
      _ => ContentType('audio', 'ogg'),
    };
    final range = request.headers.value('range');
    debugPrint('[server] ${request.method} ${request.uri.path} range=$range');
    try {
      if (live) {
        response.contentLength = bytes.length;
        for (var i = 0; i < bytes.length; i += 32768) {
          response.add(bytes.sublist(
              i, i + 32768 > bytes.length ? bytes.length : i + 32768));
          await response.flush();
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      } else {
        response.headers.set('accept-ranges', 'bytes');
        var start = 0;
        var end = bytes.length - 1;
        final match =
            range == null ? null : RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range);
        if (match != null) {
          start = int.parse(match[1]!);
          if (match[2]!.isNotEmpty) end = int.parse(match[2]!);
          response.statusCode = HttpStatus.partialContent;
          response.headers
              .set('content-range', 'bytes $start-$end/${bytes.length}');
        }
        response.contentLength = end - start + 1;
        if (request.method != 'HEAD') {
          response.add(bytes.sublist(start, end + 1));
        }
      }
      await response.close();
    } catch (e) {
      debugPrint('[server] client gone: ${e.runtimeType}');
    }
  });
  return server;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late HttpServer server;

  setUpAll(() async {
    if (_backend == 'media_kit') JustAudioMediaKit.ensureInitialized();
    server = await _serve();
  });
  tearDownAll(() => server.close(force: true));

  AudioSource song(String path) =>
      AudioSource.uri(Uri.parse('http://127.0.0.1:${server.port}/$path'));

  Future<void> play(
    List<String> paths, {
    int initialIndex = 0,
    Duration? initialPosition,
    Duration listen = const Duration(seconds: 6),
    Future<void> Function(AudioPlayer player)? then,
  }) async {
    final player = AudioPlayer(
      handleAudioSessionActivation: false,
      handleInterruptions: false,
    );
    final clock = Stopwatch()..start();
    final errors = <Object>[];
    final indexes = <int?>[];
    final subs = [
      player.playerStateStream.listen((s) => debugPrint(
          '[$_backend] ${clock.elapsedMilliseconds} ms '
          '${s.processingState.name} playing=${s.playing}')),
      player.currentIndexStream.listen(indexes.add),
      player.playbackEventStream.listen((_) {}, onError: (Object e) {
        errors.add(e);
        debugPrint('[$_backend] ${clock.elapsedMilliseconds} ms error $e');
      }),
    ];
    try {
      await player
          .setAudioSource(
            ConcatenatingAudioSource(children: paths.map(song).toList()),
            initialIndex: initialIndex,
            initialPosition: initialPosition,
          )
          .timeout(const Duration(seconds: 20));
      debugPrint('[$_backend] loaded in ${clock.elapsedMilliseconds} ms');
      unawaited(player.play());
      await Future<void>.delayed(listen);
      debugPrint('[$_backend] position=${player.position} '
          'duration=${player.duration} index=${player.currentIndex} '
          'indexes=$indexes errors=$errors');
      expect(errors, isEmpty);
      expect(player.playing, isTrue);
      expect(player.processingState, ProcessingState.ready);
      expect(player.currentIndex, initialIndex);
      final from = initialPosition ?? Duration.zero;
      expect(player.position, greaterThan(from + const Duration(seconds: 2)));
      expect(player.position, lessThan(from + listen + const Duration(seconds: 2)));
      await then?.call(player);
    } finally {
      await player.stop();
      for (final sub in subs) {
        await sub.cancel();
      }
      await player.dispose();
    }
  }

  for (final path in [
    'file/song.mp3',
    'file/song.flac',
    'live/song.mp3',
  ]) {
    testWidgets('plays $path', (tester) async {
      await play([path]);
    });
  }

  testWidgets('starts inside the queue', (tester) async {
    await play(['file/song.mp3', 'file/song.flac', 'live/song.mp3'],
        initialIndex: 1);
  });

  testWidgets('resumes where the song stopped', (tester) async {
    await play(['file/song.mp3'],
        initialPosition: const Duration(seconds: 20));
  });

  testWidgets('goes to the next song, pauses and plays again', (tester) async {
    await play(['file/song.mp3', 'file/song.flac'], then: (player) async {
      await player.seekToNext();
      await Future<void>.delayed(const Duration(seconds: 4));
      expect(player.currentIndex, 1);
      expect(player.position, greaterThan(const Duration(seconds: 1)));
      await player.pause();
      await Future<void>.delayed(const Duration(seconds: 1));
      final paused = player.position;
      await Future<void>.delayed(const Duration(seconds: 2));
      expect((player.position - paused).inMilliseconds.abs(), lessThan(300));
      unawaited(player.play());
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(player.position, greaterThan(paused + const Duration(seconds: 1)));
    });
  });
}
