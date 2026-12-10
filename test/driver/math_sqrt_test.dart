@TestOn('mac-os')
@Tags(['native', 'smoke'])
library;

import 'dart:io';

import 'package:test/test.dart';

import '../support/hosts.dart';

void main() {
  test(
    'C calls sqrt with runtime doubles and mixed scalar arguments',
    () async {
      final host = Host.native!;
      for (final optimized in [false, true]) {
        final mode = 'mir-$optimized';
        final root = 'build/test/math_sqrt/$mode';
        expect(File('$root/math_sqrt.o').lengthSync(), 344, reason: mode);
        expect(
          await host.run(
            '$root/caller',
            arguments: const [
              '9',
              '2',
              '0',
              '-0',
              '-4',
              'nan',
              'inf',
              '-inf',
              '0x1p-1074',
            ],
          ),
          (
            code: 0,
            output:
                '0x1.8p+1\n0x1.6a09e667f3bcdp+0\n0x0p+0\n-0x0p+0\n'
                'nan\nnan\ninf\nnan\n0x1p-537\n',
            errors: '',
          ),
          reason: mode,
        );
        final calls = 'build/test/math_sqrt_calls/$mode';
        expect(
          File('$calls/math_sqrt_calls.o').lengthSync(),
          optimized ? 1208 : 1248,
          reason: mode,
        );
        expect(await host.run('$calls/caller'), (
          code: 0,
          output: '25 3 3 2 2\n',
          errors: '',
        ), reason: mode);
      }
    },
  );
}
