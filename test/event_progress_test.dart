import 'package:test/test.dart';

import 'support/compile.dart';

void main() {
  test('ready port messages and timers get a turn during I/O', () async {
    final built = await buildDefault('test/event_progress/io.dart');
    await expectRuns(built.executable, output: 'ready events ran during I/O\n');
  });
}
