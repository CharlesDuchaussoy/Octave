import 'package:flutter_test/flutter_test.dart';
import 'package:musly/octave/desktop/media_panel_info.dart';

void main() {
  test('title and cover are sent once per song, not at each tick', () {
    final panel = MediaPanelInfo();
    expect(panel.changed('a', 'https://srv/cover/a'), isTrue);
    for (var tick = 0; tick < 10; tick++) {
      expect(panel.changed('a', 'https://srv/cover/a'), isFalse);
    }
    expect(panel.changed('b', 'https://srv/cover/b'), isTrue);
    // The cover arrives a bit later for the same song: sent again.
    expect(panel.changed('b', null), isTrue);
  });

  test('only a web address is given as the cover', () {
    expect(MediaPanelInfo.thumbnail('https://srv/rest/getCoverArt?id=1'),
        'https://srv/rest/getCoverArt?id=1');
    expect(MediaPanelInfo.thumbnail('http://192.168.1.2/cover'),
        'http://192.168.1.2/cover');
    expect(MediaPanelInfo.thumbnail('file:///C:/cache/cover.jpg'), isNull);
    expect(MediaPanelInfo.thumbnail(Uri.file('').toString()), isNull);
    expect(MediaPanelInfo.thumbnail(null), isNull);
  });
}
