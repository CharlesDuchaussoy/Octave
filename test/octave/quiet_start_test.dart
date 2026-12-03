import 'package:flutter_test/flutter_test.dart';
import 'package:musly/octave/playback/quiet_start.dart';

void main() {
  Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

  test('background work waits for the first song', () async {
    final gate = QuietStart(limit: const Duration(seconds: 30));
    var started = false;
    gate.done.then((_) => started = true);

    await wait(50);
    expect(started, isFalse);

    gate.open();
    await wait(0);
    expect(started, isTrue);
  });

  test('without any song, it starts anyway after the limit', () async {
    final gate = QuietStart(limit: const Duration(milliseconds: 100));
    var started = false;
    gate.done.then((_) => started = true);

    await wait(30);
    expect(started, isFalse);
    await wait(150);
    expect(started, isTrue);
  });

  test('work asked after the first song starts at once', () async {
    final gate = QuietStart()..open();
    var started = false;
    gate.done.then((_) => started = true);
    await wait(0);
    expect(started, isTrue);
  });
}
