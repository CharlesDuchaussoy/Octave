import 'package:flutter_test/flutter_test.dart';
import 'package:musly/models/song.dart';
import 'package:musly/octave/playlist/playlist_sort.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final songs = [
    Song(id: '1', title: 'Zébulon', artist: 'Mano', album: 'B', track: 2,
        year: 1999, duration: 200, created: DateTime(2024, 1, 1)),
    Song(id: '2', title: 'étoile', artist: 'Alain', album: 'A', track: 1,
        year: 2020, duration: 100, created: DateTime(2025, 6, 1)),
    Song(id: '3', title: 'Banane', artist: 'Mano', album: 'B', track: 1,
        duration: 300),
    Song(id: '4', title: 'avion', artist: 'Mano', album: 'A', track: 3,
        year: 2020, duration: 100, created: DateTime(2023, 1, 1)),
  ];
  List<String> ids(PlaylistSort sort) =>
      [for (final s in sortPlaylist(songs, sort)) s.id];

  test('playlist order, as is and reversed', () {
    expect(ids(PlaylistSort.playlist), ['1', '2', '3', '4']);
    expect(ids(PlaylistSort.playlistReversed), ['4', '3', '2', '1']);
  });

  test('titles ignore case and accents', () {
    expect(ids(PlaylistSort.titleAsc), ['4', '3', '2', '1']);
    expect(ids(PlaylistSort.titleDesc), ['1', '2', '3', '4']);
  });

  test('artist, then album, then track number', () {
    expect(ids(PlaylistSort.artistAsc), ['2', '4', '3', '1']);
    expect(ids(PlaylistSort.albumAsc), ['2', '4', '3', '1']);
  });

  test('songs without a year or a date come last, both ways', () {
    expect(ids(PlaylistSort.yearNewest), ['2', '4', '1', '3']);
    expect(ids(PlaylistSort.yearOldest), ['1', '2', '4', '3']);
    expect(ids(PlaylistSort.recentlyAdded), ['2', '1', '4', '3']);
  });

  test('equal durations keep the playlist order', () {
    expect(ids(PlaylistSort.durationLongest), ['3', '1', '2', '4']);
    expect(ids(PlaylistSort.durationShortest), ['2', '4', '1', '3']);
  });

  test('each playlist keeps its own sort', () async {
    SharedPreferences.setMockInitialValues({});
    await PlaylistSortStore.save('a', PlaylistSort.artistAsc);
    expect(await PlaylistSortStore.load('a'), PlaylistSort.artistAsc);
    expect(await PlaylistSortStore.load('b'), PlaylistSort.playlist);
    await PlaylistSortStore.save('a', PlaylistSort.playlist);
    expect(await PlaylistSortStore.load('a'), PlaylistSort.playlist);
  });
}
