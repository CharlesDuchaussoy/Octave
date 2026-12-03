import 'package:flutter_test/flutter_test.dart';
import 'package:musly/octave/playback/position_checkpoint.dart';

void main() {
  Duration s(int seconds) => Duration(seconds: seconds);

  test('a playing song is saved every 5 seconds, not at each tick', () {
    final c = PositionCheckpoint();
    expect(c.due('a', s(0)), isTrue);
    final saves = [
      for (var ms = 200; ms <= 16000; ms += 200)
        if (c.due('a', Duration(milliseconds: ms))) ms,
    ];
    expect(saves, [5000, 10000, 15000]);
  });

  test('a new song is saved at once', () {
    final c = PositionCheckpoint();
    c.due('a', s(42));
    expect(c.due('b', s(0)), isTrue);
    expect(c.due('b', s(1)), isFalse);
  });

  test('a seek backward is saved too', () {
    final c = PositionCheckpoint();
    c.due('a', s(120));
    expect(c.due('a', s(10)), isTrue);
  });
}
