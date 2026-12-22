@TestOn('windows')
library;

import 'dart:convert';
import 'dart:io';

import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/word_builder.dart';
import 'package:dartc_object/coff.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_x86_64/dartc_x86_64.dart';
import 'package:test/test.dart';

/// Each argument has the place of its position, and what is used after a call
/// stays in registers that the callee keeps.
LirFunction _mix() {
  final f = WordBuilder(_named('mix')), b = f.block(6);
  final [p, q, r, s, t, u] = b.parameters;
  final told = b.add(
    CallDirect(_named('tell'), [
      t,
      u,
      q,
      p,
      r,
      s,
    ], signature: const CallSignature(doubles: {0, 2, 5}, returnsDouble: true)),
  );
  final product = b.add(BinaryF64(.multiply, q, s));
  final words = b.add(SignedI64ToF64(b.add(MulI64(r, u))));
  final sum = b.add(BinaryF64(.add, b.add(BinaryF64(.add, product, t)), words));
  b.end = Return(b.add(BinaryF64(.add, told, sum)));
  return f.finish(
    signature: const CallSignature(doubles: {1, 3, 4}, returnsDouble: true),
  );
}

LirFunction _vary() {
  final f = WordBuilder(_named('vary')), b = f.block(4);
  final [p, q, r, s] = b.parameters;
  b.end = Return(
    b.add(
      CallDirect(
        _named('gather'),
        [b.number(5), q, p, s, r, q],
        signature: const CallSignature(doubles: {1, 3, 5}),
        variadic: true,
      ),
    ),
  );
  return f.finish(signature: const CallSignature(doubles: {1, 3}));
}

/// The frame is larger than the pages that Windows adds to a stack at once.
LirFunction _large() {
  const bytes = 100000;
  final f = WordBuilder(_named('large')), b = f.block(1);
  final n = b.parameters.single, buffer = b.add(StackSpace(bytes));
  b.add(CallDirect(_named('fill'), [buffer, b.number(bytes), n]));
  final last = b.add(LoadWord(buffer, .word, bytes - 8));
  b.end = Return(b.add(AddI64(last, n)));
  return f.finish();
}

Declaration _named(String name) => (library: 'test', name: name);

const _caller = r'''
#include <stdarg.h>
#include <stdio.h>
#include <string.h>

extern "C" {
double mix(long long, double, long long, double, double, long long);
long long vary(long long, double, long long, double);
long long large(long long);

double tell(double t, long long u, double q, long long p, long long r,
            double s) {
  if (p < 0) throw 1;
  return t + 10 * u + 100 * q + 1000 * p + 10000 * r + 100000 * s;
}

long long gather(long long count, ...) {
  va_list all;
  va_start(all, count);
  long long sum = 0;
  for (long long i = 0; i < count; i++) {
    sum = 10 * sum + (i % 2 ? va_arg(all, long long)
                            : (long long)va_arg(all, double));
  }
  va_end(all);
  return sum;
}

void fill(long long *buffer, long long bytes, long long n) {
  if (n < 0) throw 2;
  memset(buffer, 0, bytes);
  buffer[bytes / 8 - 1] = 35;
}
}

volatile double half = 0.5;
volatile long long three = 3;

int main() {
  double a = half, b = a * 3, c = a * 5, d = a * 7;
  long long i = three, j = i * 3, k = i * 5, l = i * 7, m = i * 9;
  double mixed = mix(1, 2, 3, 4, 5, 6);
  long long varied = vary(1, 2, 3, 4), filled = large(7);
  int caught = 0;
  try {
    mix(-1, 2, 3, 4, 5, 6);
  } catch (int e) {
    caught = e;
  }
  try {
    large(-1);
  } catch (int e) {
    caught = 10 * caught + e;
  }
  printf("%g %lld %lld %d\n", mixed, varied, filled, caught);
  printf("%g %g %g %g %lld %lld %lld %lld %lld", a, b, c, d, i, j, k, l, m);
}
''';

void main() {
  test('C++ calls code that calls it back, and unwinds it', () {
    final work = Directory.systemTemp.createTempSync('dartc_windows');
    addTearDown(() => work.deleteSync(recursive: true));
    File file(String name) =>
        File('${work.path}${Platform.pathSeparator}$name');
    final object = file('object.obj')
      ..writeAsBytesSync(
        writeCoffObject(
          NativeObject(
            TextSection.assemble([
              for (final f in [_mix(), _vary(), _large()])
                compileFunction(
                  f,
                  f.declaration.name,
                  (d) => d.name,
                  abi: .windows,
                ),
            ]),
            exports: const {'mix': 'mix', 'vary': 'vary', 'large': 'large'},
            externals: const ['tell', 'gather', 'fill'],
          ),
          .x64,
        ),
      );
    final caller = file('caller.cc')..writeAsStringSync(_caller);
    final program = file('caller.exe');
    final compiled = Process.runSync('clang++', [
      '-O2',
      caller.path,
      object.path,
      '-o',
      program.path,
    ]);
    expect(compiled.exitCode, 0, reason: '${compiled.stderr}');
    final result = Process.runSync(program.path, const []);
    // tell: 5 + 60 + 200 + 1000 + 30000 + 400000, and then 8 + 5 + 18.
    expect(
      (result.exitCode, const LineSplitter().convert('${result.stdout}')),
      (0, ['431296 21432 42 12', '0.5 1.5 2.5 3.5 3 9 15 21 27']),
    );
  });
}
