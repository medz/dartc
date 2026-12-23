import 'dart:ffi' show Abi;

import 'optimization.dart';
import 'target.dart';

/// Additional native threads in the generated program. The calling thread
/// always participates. Only independent work can use these threads.
final class const Parallelism._(final int resident, final int? maximum) {
  /// No automatic parallelism.
  static const off = Parallelism._(0, 0);

  /// Adapt both the number of resident workers and the limit to demand.
  static const auto = Parallelism._(0, null);

  /// Workers are started on demand. Keep up to [resident] once started.
  /// A null [maximum] leaves expansion to the scheduler.
  factory(int resident, {int? maximum}) {
    if (resident < 0) throw RangeError.value(resident, 'resident');
    if (maximum != null && maximum < resident) {
      throw RangeError.range(maximum, resident, null, 'maximum');
    }
    return Parallelism._(resident, maximum);
  }

  /// Parses the value of `--parallel`. All counts exclude the caller.
  static Parallelism? tryParse(String value) {
    if (value == 'auto') return auto;
    if (value == '0') return off;
    int? count(String word) {
      if (word.isEmpty || word.codeUnits.any((c) => c < 48 || c > 57)) {
        return null;
      }
      return int.tryParse(word, radix: 10);
    }

    if (value.split(',') case [final first, final last]) {
      final n = count(first);
      if (n == null) return null;
      if (last == 'auto') return Parallelism(n);
      final limit = last == 'none' ? n : count(last);
      if (limit != null && limit >= n) return Parallelism(n, maximum: limit);
    }
    return null;
  }

  @override
  String toString() => switch (maximum) {
    0 => '0',
    null => resident == 0 ? 'auto' : '$resident,auto',
    _ when maximum == resident => '$resident,none',
    _ => '$resident,$maximum',
  };
}

/// How to compile.
final class const CompileOptions({
  final Target? _target,

  /// What is done to make programs fast.
  final Set<Optimization> optimizations = const {...Optimization.values},

  /// What `String.fromEnvironment` and the like know.
  final Map<String, String> environment = const {},

  /// Whether programs check assertions.
  final bool checksAssertions = false,

  /// Whether programs collect before every allocation.
  final bool collectsAlways = false,

  /// Whether executables and shared libraries name their functions for tools
  /// like profilers.
  final bool namesFunctions = false,

  /// Scheduling policy for independent work in generated SSA code.
  final Parallelism parallel = .off,
}) {
  /// What the result runs on: this machine, unless another target was given.
  Target get target =>
      _target ??
      hostTarget ??
      (throw UnsupportedError('dartc builds no programs for this machine.'));
}

/// What this machine runs, if it is supported.
Target? get hostTarget => switch (Abi.current()) {
  .macosArm64 => .macosArm64,
  .macosX64 => .macosX64,
  .linuxArm64 => .linuxArm64,
  .linuxX64 => .linuxX64,
  .windowsArm64 => .windowsArm64,
  .windowsX64 => .windowsX64,
  _ => null,
};

/// What can be made of a library.
enum LibraryKind() {
  object,
  static,
  shared,
}
