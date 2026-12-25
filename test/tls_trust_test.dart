@Tags(['native'])
@Timeout(Duration(minutes: 6))
library;

import 'package:test/test.dart';

import 'support/compile.dart';

/// Whom `pub/tls` trusts where the system decides. Its other tests are the same
/// on every system.
void main() {
  if (target.kernel == .linux) return;
  test('a program asks macOS or Windows whom to trust', () async {
    final executable = await buildByCommand(
      'pub/tls/test/system_trust_test.dart',
      flags: ['--enable-asserts'],
    );
    await expectRuns(executable);
  });
}
