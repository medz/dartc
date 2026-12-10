import 'package:dartc_compiler/native.dart';

/// A lowering pass shared only by targets with the same OS and compiler mode.
/// Machine code is still emitted separately for each architecture.
typedef LanguageBuild = ({
  OperatingSystem system,
  bool optimizes,
  bool collectsAlways,
  List<Target> emitOnly,
});

Iterable<LanguageBuild> languageBuilds(
  Iterable<Target> nativeTargets, {
  required bool isLong,
  bool emitsOtherTargets = true,
}) sync* {
  final native = nativeTargets.toSet();
  for (final system in OperatingSystem.values) {
    final runs = native.any((target) => target.system == system);
    final others = [
      if (emitsOtherTargets)
        for (final target in Target.values)
          if (target.system == system && !native.contains(target)) target,
    ];
    if (!runs && others.isEmpty) continue;
    if (runs) {
      yield (
        system: system,
        optimizes: false,
        collectsAlways: false,
        emitOnly: [],
      );
    }
    yield (
      system: system,
      optimizes: true,
      collectsAlways: false,
      emitOnly: others,
    );
    if (runs && !isLong) {
      yield (
        system: system,
        optimizes: true,
        collectsAlways: true,
        emitOnly: [],
      );
    }
  }
}
