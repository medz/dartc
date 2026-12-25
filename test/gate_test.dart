/// Tests what tool/gate.dart lets pass.
library;

import 'dart:convert';

import 'package:test/test.dart';

import '../tool/gate.dart' as gate;
import '../tool/gate_rules.dart' show Limits, SizeLimit;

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

  group('a limit of bytes', () {
    Map<String, Object?> compiler(
      int size,
      SizeLimit limit, {
      int accepted = 0,
      String? fixes,
      List<String> counted = const [],
    }) => {
      'bytes': {'dartc': size},
      'limits': jsonDecode(jsonEncode(Limits({'dartc': limit}, counted))),
      'accepted': {
        if (accepted > 0)
          'reason.json': {
            'why': 'It pays.',
            'fixes': ?fixes,
            'bytes': {'dartc': accepted},
          },
      },
    };
    const limit = SizeLimit(1000, 1000, loan: 50);

    test('holds against accepted rises', () {
      final before = compiler(1000, limit);
      expect(
        gate.judge(before, compiler(1050, limit, accepted: 50), null).failures,
        isEmpty,
      );
      final (:failures, :moves) = gate.judge(
        before,
        compiler(1051, limit, accepted: 51),
        null,
      );
      expect(
        failures.single,
        startsWith('- bytes of dartc: 1051, 1 more than its limit of 1050.'),
      );
      expect(moves, isEmpty);
    });

    test('lets pass what does not grow', () {
      final before = compiler(1100, limit);
      for (final size in [1100, 1090]) {
        expect(
          gate.judge(before, compiler(size, limit), null).failures,
          isEmpty,
        );
      }
    });

    test('may fall in a change but not rise', () {
      final before = compiler(1000, limit);
      for (final lower in [
        const SizeLimit(1000, 1000, loan: 49),
        const SizeLimit(1000, 990, loan: 50),
      ]) {
        expect(
          gate.judge(before, compiler(1000, lower), null).failures,
          isEmpty,
        );
      }
      for (final edited in [
        compiler(1000, const SizeLimit(1000, 1000, loan: 51)),
        compiler(1000, limit, counted: ['reason.json']),
      ]) {
        expect(
          gate.judge(before, edited, null).failures.single,
          startsWith('- bench/gate/limits.json: only the daily run'),
        );
      }
      final without = {
        ...before,
        'limits': {'bytes': <String, Object?>{}, 'counted': <Object?>[]},
      };
      expect(gate.judge(before, without, null).failures, isEmpty);
    });

    test('gives way to a fix, which is then owed', () {
      final before = compiler(1040, limit);
      final after = compiler(1070, limit, accepted: 30, fixes: '#1');
      expect(gate.judge(before, after, null).failures, isEmpty);
      expect(
        gate
            .judge(
              before,
              compiler(1081, limit, accepted: 30, fixes: '#1'),
              null,
            )
            .failures,
        hasLength(2),
      );
      // The limit had room for ten of its bytes.
      final next = Limits.of(after['limits']).after(after);
      expect(next.bytes['dartc']!.toJson(), {
        'start': 1000,
        'lowest': 1000,
        'loan': 70,
        'owed': 70,
      });
      expect(next.counted, ['reason.json']);
      expect(
        jsonEncode(next.after(after)),
        jsonEncode(next),
        reason: 'It counts once.',
      );
    });

    test('follows the lowest size of a small program', () {
      var limit = const SizeLimit(1000, 1000);
      for (final (size, bytes) in [(1000, 1000), (900, 900), (940, 900)]) {
        limit = limit.after(size);
        expect(limit.bytes, bytes, reason: 'at $size');
      }
    });

    test('leaves a large program half of what it lost, up to 0.5%', () {
      var limit = const SizeLimit(6000000, 6000000);
      for (final (size, bytes) in [
        (6000000, 6000000),
        (5980000, 5990000),
        (5980000, 5990000),
        (5989000, 5990000),
        (5980000, 5990000),
        (5600000, 5628000),
      ]) {
        limit = limit.after(size);
        expect(limit.bytes, bytes, reason: 'at $size');
      }
    });

    test('lends once', () {
      var limit = const SizeLimit(1000, 1000, loan: 50);
      for (final (size, bytes) in [
        (1000, 1050),
        (1030, 1050),
        (1020, 1040),
        (1040, 1040),
        (1000, 1000),
        (1000, 1000),
      ]) {
        limit = limit.after(size);
        expect(limit.bytes, bytes, reason: 'at $size');
      }
      expect(limit.toJson(), {'start': 1000, 'lowest': 1000});
    });

    test('is that of the files that main has', () {
      const limits = Limits({
        'gone': SizeLimit(10, 10),
        'kept': SizeLimit(20, 20),
      });
      final next = limits.after({
        'bytes': {'new': 30, 'kept': 20},
        'accepted': <String, Object?>{},
      });
      expect(next.bytes.keys, ['kept', 'new']);
      expect(next.bytes['new']!.bytes, 30);
    });
  });
}
