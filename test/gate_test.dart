/// Tests what tool/gate.dart lets pass.
library;

import 'dart:io';

import 'package:dartc_digest/dartc_digest.dart';
import 'package:test/test.dart';

import '../tool/gate.dart' as gate;
import '../tool/patches.dart';

/// What the gate measures of a program that runs [code] instructions besides
/// the [frames] that find its frames.
Map<String, Object?> _run(
  int code,
  int frames, {
  Map<String, Object?> accepted = const {},
}) => {
  'bytes': {'kept': 4664},
  'instructions': {'run kept': code},
  'frame lookups': {'run kept': frames},
  'accepted': accepted,
};

void main() {
  // The counts of `kept` before and after #475, which made other code shorter.
  const code = 391391851, frames = 6416318;
  final before = _run(code, frames);

  test('finding frames may take longer where code moved', () {
    final (:failures, :moves) = gate.judge(
      before,
      _run(391145463, 11325034),
      null,
    );
    expect(failures, isEmpty);
    expect(moves, isEmpty);
  });

  test('finding frames may add 3% of the program', () {
    const limit = frames + (code + frames) * 3 ~/ 100;
    expect(gate.judge(before, _run(code, limit), null).failures, isEmpty);
    final (:failures, :moves) = gate.judge(before, _run(code, limit + 1), null);
    expect(
      failures.single,
      allOf(
        startsWith('- frame lookups of run kept: ${limit + 1}, '),
        endsWith(' Its instructions, counted apart: $code, 0 more.'),
      ),
    );
    expect(moves, {
      'frame lookups': {'run kept': limit + 1 - frames},
    });
  });

  test('other code of a program may not run longer', () {
    for (final more in [1, code ~/ 100]) {
      // Not even if finding frames takes less.
      final (:failures, :moves) = gate.judge(
        before,
        _run(code + more, frames - more),
        null,
      );
      expect(
        failures.single,
        allOf(
          startsWith('- instructions of run kept: ${code + more}, $more more '),
          endsWith(
            ' Its frame lookups, counted apart: ${frames - more}, $more less.',
          ),
        ),
      );
      expect(moves, {
        'instructions': {'run kept': more},
      });
      final accepted = {
        'reason.json': {'why': 'It pays.', ...moves},
      };
      expect(
        gate
            .judge(before, _run(code + more, frames, accepted: accepted), null)
            .failures,
        isEmpty,
      );
    }
  });

  test('rises that pass add up to the same limits since a release', () {
    const whole = code + frames;
    const almost = frames + whole * 29 ~/ 1000;
    final (:failures, moves: _) = gate.judge(
      _run(code, almost),
      _run(code, almost + whole ~/ 500),
      before,
    );
    expect(failures.single, contains('more than the release, at $frames'));
  });

  test('the empty places of the compiler may grow by 64 KiB', () {
    Map<String, Object?> compiler(int empty) => {
      'bytes': {'dartc': 12000000},
      'empty table places': {'dartc': empty},
      'accepted': <String, Object?>{},
    };
    final before = compiler(400000);
    expect(gate.judge(before, compiler(465536), null).failures, isEmpty);
    final (:failures, :moves) = gate.judge(before, compiler(465537), null);
    expect(
      failures.single,
      startsWith('- empty table places of dartc: 465537, 65537 more '),
    );
    expect(moves, {
      'empty table places': {'dartc': 65537},
    });
  });

  test('the empty places of dart_style may grow by 4 KiB', () {
    Map<String, Object?> large(int size, int empty) => {
      'bytes': {'dart_style': size},
      'empty table places': {'dart_style': empty},
      'accepted': <String, Object?>{},
    };
    final before = large(2300000, 44000);
    // Less code with more empty places, as tables that moved leave them.
    expect(gate.judge(before, large(2298860, 45428), null).failures, isEmpty);
    expect(gate.judge(before, large(2300000, 48096), null).failures, isEmpty);
    expect(
      gate.judge(before, large(2300000, 48097), null).failures.single,
      startsWith('- empty table places of dart_style: 48097, 4097 more '),
    );
  });

  test('a checkout whose patch changed since it was applied is refused', () {
    final checkout = Directory.systemTemp.createTempSync('dartc-patches-');
    addTearDown(() => checkout.deleteSync(recursive: true));
    File file(String path) =>
        File('${checkout.path}/$path')..parent.createSync(recursive: true);
    final patch = file('patches/a@1.0.0.patch')..writeAsStringSync('one');
    expect(stalePatches(checkout), contains('a@1.0.0.patch is not applied'));
    file('.dart_tool/patchwork/a@1.0.0/.patchwork/applied.json')
        .writeAsStringSync(
          '{"patchSha256": "${hexOf(sha256(patch.readAsBytesSync()))}"}',
        );
    expect(stalePatches(checkout), isNull);
    patch.writeAsStringSync('two');
    expect(stalePatches(checkout), contains('patchwork undo a,'));
  });
}
