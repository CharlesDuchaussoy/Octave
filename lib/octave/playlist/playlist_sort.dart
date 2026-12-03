import 'package:shared_preferences/shared_preferences.dart';

import '../../models/song.dart';

/// How a playlist is shown and played. The playlist itself on the server is
/// never reordered: this only changes the view on this device.
enum PlaylistSort {
  playlist,
  playlistReversed,
  titleAsc,
  titleDesc,
  artistAsc,
  albumAsc,
  yearNewest,
  yearOldest,
  recentlyAdded,
  durationLongest,
  durationShortest,
}

/// [songs] in the order of [sort]. Ties keep the playlist order, and songs
/// without the sorted value (no year, no date) always come last.
List<Song> sortPlaylist(List<Song> songs, PlaylistSort sort) {
  final indexed = List.generate(songs.length, (i) => (i, songs[i]));
  int byText(String? a, String? b) {
    final x = _key(a), y = _key(b);
    if (x.isEmpty != y.isEmpty) return x.isEmpty ? 1 : -1;
    return x.compareTo(y);
  }

  int byNumber(num? a, num? b, {required bool descending}) {
    if ((a == null) != (b == null)) return a == null ? 1 : -1;
    if (a == null) return 0;
    return descending ? b!.compareTo(a) : a.compareTo(b!);
  }

  int albumTrack((int, Song) a, (int, Song) b) {
    final album = byText(a.$2.album, b.$2.album);
    if (album != 0) return album;
    return byNumber(a.$2.track, b.$2.track, descending: false);
  }

  int Function((int, Song), (int, Song))? compare;
  switch (sort) {
    case PlaylistSort.playlist:
      return List.of(songs);
    case PlaylistSort.playlistReversed:
      return songs.reversed.toList();
    case PlaylistSort.titleAsc:
      compare = (a, b) => byText(a.$2.title, b.$2.title);
    case PlaylistSort.titleDesc:
      compare = (a, b) {
        final x = _key(a.$2.title), y = _key(b.$2.title);
        if (x.isEmpty != y.isEmpty) return x.isEmpty ? 1 : -1;
        return y.compareTo(x);
      };
    case PlaylistSort.artistAsc:
      compare = (a, b) {
        final artist = byText(a.$2.artist, b.$2.artist);
        return artist != 0 ? artist : albumTrack(a, b);
      };
    case PlaylistSort.albumAsc:
      compare = albumTrack;
    case PlaylistSort.yearNewest:
    case PlaylistSort.yearOldest:
      compare = (a, b) {
        final year = byNumber(a.$2.year, b.$2.year,
            descending: sort == PlaylistSort.yearNewest);
        return year != 0 ? year : albumTrack(a, b);
      };
    case PlaylistSort.recentlyAdded:
      compare = (a, b) => byNumber(a.$2.created?.millisecondsSinceEpoch,
          b.$2.created?.millisecondsSinceEpoch,
          descending: true);
    case PlaylistSort.durationLongest:
    case PlaylistSort.durationShortest:
      compare = (a, b) => byNumber(a.$2.duration, b.$2.duration,
          descending: sort == PlaylistSort.durationLongest);
  }
  indexed.sort((a, b) {
    final c = compare!(a, b);
    return c != 0 ? c : a.$1.compareTo(b.$1);
  });
  return [for (final e in indexed) e.$2];
}

/// Lowercase, without accents, so « Éric » sorts with « eric », not after z.
String _key(String? text) {
  final s = (text ?? '').trim().toLowerCase();
  final out = StringBuffer();
  for (final r in s.runes) {
    out.write(_sansAccent[String.fromCharCode(r)] ?? String.fromCharCode(r));
  }
  return out.toString();
}

const _sansAccent = {
  'à': 'a', 'â': 'a', 'ä': 'a', 'á': 'a', 'ã': 'a', 'å': 'a', //
  'ç': 'c',
  'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e', //
  'î': 'i', 'ï': 'i', 'í': 'i', 'ì': 'i', //
  'ñ': 'n',
  'ô': 'o', 'ö': 'o', 'ó': 'o', 'ò': 'o', 'õ': 'o', //
  'ù': 'u', 'û': 'u', 'ü': 'u', 'ú': 'u', //
  'ÿ': 'y', 'œ': 'oe', 'æ': 'ae',
};

/// The sort chosen for each playlist, kept on this device.
class PlaylistSortStore {
  static String _keyFor(String playlistId) => 'octave_playlist_sort_$playlistId';

  static Future<PlaylistSort> load(String playlistId) async {
    final prefs = await SharedPreferences.getInstance();
    final name = prefs.getString(_keyFor(playlistId));
    return PlaylistSort.values.firstWhere((s) => s.name == name,
        orElse: () => PlaylistSort.playlist);
  }

  static Future<void> save(String playlistId, PlaylistSort sort) async {
    final prefs = await SharedPreferences.getInstance();
    if (sort == PlaylistSort.playlist) {
      await prefs.remove(_keyFor(playlistId));
    } else {
      await prefs.setString(_keyFor(playlistId), sort.name);
    }
  }
}
