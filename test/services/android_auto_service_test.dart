import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:musly/models/models.dart';
import 'package:musly/services/android_auto_service.dart';
import 'package:musly/services/offline_service.dart';
import 'package:musly/services/subsonic_service.dart';
import 'package:audio_service/audio_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MockSubsonicService extends Mock implements SubsonicService {}
class MockOfflineService extends Mock implements OfflineService {}
class MockPlayerDelegate extends Mock implements AndroidAutoDelegate {}
class MockLibraryDelegate extends Mock implements AndroidAutoLibraryDelegate {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockSubsonicService mockSubsonic;
  late MockOfflineService mockOffline;
  late MockPlayerDelegate mockPlayer;
  late MockLibraryDelegate mockLibrary;
  late AndroidAutoService service;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    mockSubsonic = MockSubsonicService();
    mockOffline = MockOfflineService();
    mockPlayer = MockPlayerDelegate();
    mockLibrary = MockLibraryDelegate();

    when(() => mockPlayer.preparePlayback()).thenAnswer((_) async {});
    when(() => mockOffline.isOfflineMode).thenReturn(false);
    when(() => mockSubsonic.getCoverArtUrl(any(), size: any(named: 'size'))).thenReturn('http://cover.url');
    when(() => mockLibrary.getCoverArtUrl(any())).thenReturn('http://cover.url');
    when(() => mockLibrary.hasRadioStations).thenReturn(true);

    service = AndroidAutoService(
      subsonicService: mockSubsonic,
      offlineService: mockOffline,
    );
    service.setPlayerDelegate(mockPlayer);
    service.setLibraryDelegate(mockLibrary);
  });

  group('getChildren root', () {
    test('returns standard root items when not playing and no queue', () async {
      when(() => mockPlayer.currentSong).thenReturn(null);
      when(() => mockPlayer.queue).thenReturn([]);

      final items = await service.getChildren(AudioService.browsableRootId);
      
      expect(items.length, 9); // Recent, Favorites, Albums, Artists, Playlists, Genres, Radio, Downloads, Shuffle
      expect(items.map((e) => e.id), containsAll([
        'AUTO_RECENT', 'AUTO_FAVORITES', 'AUTO_ALBUMS', 'AUTO_ARTISTS',
        'AUTO_PLAYLISTS', 'AUTO_GENRES', 'AUTO_RADIO', 'AUTO_DOWNLOADS', 'AUTO_SHUFFLE'
      ]));
    });

    test('leaves Radio out when the server has no stations', () async {
      when(() => mockPlayer.currentSong).thenReturn(null);
      when(() => mockPlayer.queue).thenReturn([]);
      when(() => mockLibrary.hasRadioStations).thenReturn(false);

      final items = await service.getChildren(AudioService.browsableRootId);

      expect(items.length, 8);
      expect(items.map((e) => e.id), isNot(contains('AUTO_RADIO')));
    });

    test('includes Now Playing and Queue when active', () async {
      final song = Song(id: '1', title: 'Test', artist: 'Artist');
      when(() => mockPlayer.currentSong).thenReturn(song);
      when(() => mockPlayer.queue).thenReturn([song]);

      final items = await service.getChildren(AudioService.browsableRootId);
      
      expect(items.length, 11);
      expect(items.map((e) => e.id), contains(AudioService.recentRootId)); // Now Playing
      expect(items.map((e) => e.id), contains('AUTO_QUEUE'));
    });
  });

  group('getChildren categories', () {
    test('recent items uses cachedAllSongs', () async {
      when(() => mockLibrary.isInitialized).thenReturn(true);
      when(() => mockLibrary.isServerOfflineMode).thenReturn(false);
      when(() => mockLibrary.cachedAllSongs).thenReturn([
        Song(id: '1', title: 'Song 1', artist: 'Artist A'),
        Song(id: '2', title: 'Song 2', artist: 'Artist B'),
      ]);

      final items = await service.getChildren('AUTO_RECENT');
      expect(items.length, 2);
      expect(items[0].title, 'Song 1');
      expect(items[0].id, 'auto_song_1');
    });

    test('albums items uses cachedAllAlbums', () async {
      when(() => mockLibrary.isInitialized).thenReturn(true);
      when(() => mockLibrary.isServerOfflineMode).thenReturn(false);
      when(() => mockLibrary.cachedAllAlbums).thenReturn([
        Album(id: 'a1', name: 'Album 1', artist: 'Artist A'),
      ]);
      when(() => mockSubsonic.getCoverArtUrl(any(), size: any(named: 'size'))).thenReturn('http://test.com/art');

      final items = await service.getChildren('AUTO_ALBUMS');
      expect(items.length, 1);
      expect(items[0].title, 'Album 1');
      expect(items[0].id, 'auto_album_a1');
    });
  });

  test('the song gets ready when the car connects', () async {
    when(() => mockPlayer.currentSong).thenReturn(null);
    when(() => mockPlayer.queue).thenReturn([]);

    await service.getChildren(AudioService.browsableRootId);

    verify(() => mockPlayer.preparePlayback()).called(1);
  });

  test('what to resume is the current song', () async {
    when(() => mockPlayer.currentSong)
        .thenReturn(Song(id: 'now', title: 'Now'));

    final items = await service.getChildren(AudioService.recentRootId);

    expect(items.single.id, 'auto_song_now');
  });

  test('the saved library shows before the server answers', () async {
    when(() => mockLibrary.isInitialized).thenReturn(false);
    when(() => mockLibrary.isServerOfflineMode).thenReturn(false);
    when(() => mockLibrary.initialize())
        .thenAnswer((_) => Completer<void>().future);
    when(() => mockLibrary.cacheLoaded).thenAnswer((_) async {});
    when(() => mockLibrary.cachedAllSongs)
        .thenReturn([Song(id: '1', title: 'Song 1')]);

    final items = await service
        .getChildren('AUTO_RECENT')
        .timeout(const Duration(seconds: 1));

    expect(items.single.title, 'Song 1');
  });

  test('a long queue is sent around the current song', () async {
    when(() => mockPlayer.queue).thenReturn(
        [for (var i = 0; i < 1000; i++) Song(id: '$i', title: 'Song $i')]);
    when(() => mockPlayer.currentIndex).thenReturn(500);

    final items = await service.getChildren('AUTO_QUEUE');

    expect(items.length, 100);
    expect(items.first.title, 'Song 495');
    expect(items[5].title, '▶ Song 500');
    expect(items[5].extras!['queueIndex'], 500);
  });

  group('playback actions', () {
    test('playFromMediaId handles shuffle', () async {
      when(() => mockPlayer.shuffleLibrary()).thenAnswer((_) => Future.value());
      
      await service.playFromMediaId('AUTO_SHUFFLE');
      
      verify(() => mockPlayer.shuffleLibrary()).called(1);
    });

    test('playFromSearch plays found song', () async {
      when(() => mockLibrary.isInitialized).thenReturn(true);
      when(() => mockLibrary.isServerOfflineMode).thenReturn(false);
      
      final song = Song(id: 's1', title: 'Search Hit');
      when(() => mockLibrary.search('test query')).thenAnswer(
        (_) => Future.value(SearchResult(songs: [song], albums: [], artists: []))
      );
      when(() => mockLibrary.cachedAllSongs).thenReturn([song]);
      when(() => mockPlayer.playSong(song, playlist: [song], startIndex: 0)).thenAnswer((_) => Future.value());

      await service.playFromSearch('test query');

      verify(() => mockPlayer.playSong(song, playlist: [song], startIndex: 0)).called(1);
    });

    group('a tapped song', () {
      final songs = [
        for (var i = 0; i < 300; i++) Song(id: 's$i', title: 'Song $i'),
      ];

      setUp(() {
        registerFallbackValue(songs.first);
        when(() => mockLibrary.isInitialized).thenReturn(true);
        when(() => mockLibrary.isServerOfflineMode).thenReturn(false);
        when(() => mockLibrary.cachedAllSongs).thenReturn(songs);
        when(() => mockPlayer.queue).thenReturn([]);
        when(() => mockPlayer.isPlaying).thenReturn(true);
        when(() => mockPlayer.play()).thenAnswer((_) async {});
        when(() => mockPlayer.skipToIndex(any())).thenAnswer((_) async {});
        when(() => mockPlayer.playSong(any(),
            playlist: any(named: 'playlist'),
            startIndex: any(named: 'startIndex'))).thenAnswer((_) async {});
      });

      test('of the paused queue starts playing', () async {
        when(() => mockPlayer.queue).thenReturn([songs[0], songs[1]]);
        when(() => mockPlayer.isPlaying).thenReturn(false);

        await service.playFromMediaId('auto_song_s1');

        verify(() => mockPlayer.skipToIndex(1)).called(1);
        verify(() => mockPlayer.play()).called(1);
      });

      test('of a playlist queues that playlist', () async {
        final list = [songs[5], songs[9], songs[2]];
        when(() => mockOffline.getLocalCoverArtPath(any())).thenReturn(null);
        when(() => mockLibrary.getPlaylist('p1')).thenAnswer((_) async =>
            Playlist(
                id: 'p1', name: 'P', songCount: 3, duration: 0, songs: list));
        await service.getChildren('auto_playlist_p1');

        await service.playFromMediaId('auto_song_s9');

        verify(() => mockPlayer.playSong(songs[9],
            playlist: list, startIndex: 1)).called(1);
      });

      test('of the library does not queue the whole library', () async {
        await service.playFromMediaId('auto_song_s10');

        final queue = verify(() => mockPlayer.playSong(songs[10],
            playlist: captureAny(named: 'playlist'),
            startIndex: 0)).captured.single as List<Song>;
        expect(queue.length, 100);
        expect(queue.first.id, 's10');
      });

      test('that the server cannot find plays nothing else', () async {
        when(() => mockLibrary.search('gone')).thenAnswer((_) async =>
            SearchResult(songs: [songs[0]], albums: [], artists: []));

        await service.playFromMediaId('auto_song_gone');

        verifyNever(() => mockPlayer.playSong(any()));
      });
    });
  });
}
