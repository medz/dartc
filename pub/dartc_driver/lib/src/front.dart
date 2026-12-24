part of '../dartc_driver.dart';

/// What the phases after the front end read of it besides the bodies. It
/// holds no syntax tree and no element, so that the analysis can end.
final class _Front(LibraryMir mir, Iterable<Declaration> missing) {
  final Declaration? start = mir.start;
  final Declaration? eventLoop = mir.eventLoop;
  final entries = mir.entries;
  final Map<String, ConstantData> constants = mir.constants;
  final Map<Declaration, ({String text, String symbol})> failures =
      mir.failures;
  final Map<int, InstanceEdges> layouts = mir.layouts;
  final GeneralTags? generalTags = mir.generalTags;
  final labels = mir.labels;
  final Features? features = mir.features;
  final bool readsTraces = mir.readsTraces;
  final bool startsIsolates = mir.startsIsolates;
  final bool servesHandles = mir.servesHandles;

  /// The words that variables hold before the program starts.
  final Map<Declaration, List<({int bits, String? reference})>> initial = {
    for (final MapEntry(:key, :value) in mir.variables.entries)
      key: ?value.initial,
  };

  /// The variables whose value a read computes first.
  final Map<
    Declaration,
    ({BindingWord given, BindingWord? single, bool isFinal})
  >
  lazy = {
    for (final MapEntry(:key, :value) in mir.variables.entries)
      if (value.initial == null)
        key: (given: value.given, single: value.single, isFinal: value.isFinal),
  };

  /// Why each function that some body names has none itself.
  final Map<Declaration, Refusal> refusals = {
    for (final id in missing) id: mir.unbuilt(id),
  };
}

extension on LibraryMir {
  /// Where and why [declaration] has no body: where building it stopped, or
  /// else its first use. Without one it is the name of [element], and that of
  /// the entry point if no source declares it.
  Refusal unbuilt(Declaration declaration, [ExecutableElement? element]) {
    if (refusals[declaration] case final node?) {
      return Refusal(
        '${unsupportedReason(node)}: ${_excerpt(node)}',
        _position(node),
      );
    }
    final target = element ?? declarations[declaration];
    final reason = target == null
        ? 'an operation on values of any type'
        : unsupportedUse(target);
    if (uses[declaration] case final use?) {
      return Refusal('$reason: ${_excerpt(use)}', _position(use));
    }
    final named = target ?? entry;
    return Refusal(reason, named == null ? null : _declared(named));
  }
}

String _excerpt(AstNode node) {
  final text = node.toSource().split('\n').first;
  return '`${text.length > 60 ? '${text.substring(0, 60)}…' : text}`';
}

typedef _Position = ({String path, int line, int column});

_Position _position(AstNode node) {
  final unit = node.root as CompilationUnit;
  final at = unit.lineInfo.getLocation(node.offset);
  return (
    path: unit.declaredFragment!.source.fullName,
    line: at.lineNumber,
    column: at.columnNumber,
  );
}

/// Where the name of [element] is.
_Position _declared(ExecutableElement element) {
  final fragment = element.firstFragment;
  final unit = fragment.libraryFragment;
  final at = unit.lineInfo.getLocation(fragment.nameOffset ?? fragment.offset);
  return (
    path: unit.source.fullName,
    line: at.lineNumber,
    column: at.columnNumber,
  );
}
