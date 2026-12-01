import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musly/models/song.dart';
import 'package:musly/octave/playback/song_cache.dart';

void main() {
  const url = 'https://music.example/rest/stream?id=a&t=secret';

  String key(String marked) => marked.split('#octave-cache=').last;

  String mark(
    Song song, {
    String? account = 'https://music.example\nme',
    int? bitRate = 192,
    String? format = 'mp3',
  }) =>
      SongCache.mark(url,
          song: song, account: account, bitRate: bitRate, format: format);

  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('a song of the library is kept, without the secrets of its address', () {
    final marked = mark(Song(id: 'a', title: 'A', size: 10));
    expect(marked, startsWith('$url#octave-cache='));
    expect(key(marked), matches(RegExp(r'^[0-9a-f]{40}$')));
    expect(key(marked), key(mark(Song(id: 'a', title: 'B', size: 10))),
        reason: 'the same file');
  });

  test('another quality, file, account or song is another entry', () {
    final song = Song(id: 'a', title: 'A', size: 10);
    final keys = {
      key(mark(song)),
      key(mark(song, bitRate: 128)),
      key(mark(song, bitRate: null, format: null)),
      key(mark(song, account: 'https://music.example\nyou')),
      key(mark(Song(id: 'a', title: 'A', size: 11))),
      key(mark(Song(id: 'b', title: 'A', size: 10))),
    };
    expect(keys.length, 6);
  });

  test('local songs, songs outside the library and other systems are not kept',
      () {
    expect(mark(Song(id: 'a', title: 'A', isLocal: true)), url);
    expect(mark(Song(id: 'a', title: 'A', isExternal: true)), url);
    expect(mark(Song(id: 'a', title: 'A'), account: null), url);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(mark(Song(id: 'a', title: 'A')), url);
  });
}
