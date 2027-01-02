part of '../dartc_frontend.dart';

/// Conditions that hold for every run of the program on its [machine], such as
/// `Platform.isWindows`. What runs only if one is false is not part of the
/// program, nor is anything that only this reaches.
extension on LibraryMir {
  /// What a getter without a receiver gives, if its body tells, or that of
  /// another one that it asks, up to [depth] of them.
  bool? _flagOf(GetterElement get, [int depth = 4]) {
    if (_isPrimitive(get)) return _machineFlag(get.name);
    if (depth == 0 ||
        isSeparate && !get.library.file.isSystem ||
        get.isOriginVariable ||
        get.isExternal ||
        get.isAsynchronous ||
        get.body.isNone ||
        !get.returnType.isDartCoreBool) {
      return null;
    }
    final source = get.source, body = get.body;
    return source.kind(body) == .expressionBody
        ? _known(source, source.left(body), depth - 1)
        : null;
  }

  bool? _machineFlag(String name) => switch (name) {
    'isDarwin' => machine.isDarwin,
    'isMobile' => machine.isMobile,
    'isWindows' => machine.isWindows,
    'isArm64' => machine.isArm64,
    'isLibrary' => isLibrary,
    _ => null,
  };

  bool? _known(Source source, Node node, int depth) {
    bool? of(Node part) => _known(source, part, depth);
    switch (source.kind(node)) {
      case .trueLiteral:
        return true;
      case .falseLiteral:
        return false;
      case .parenthesized:
        return of(source.left(node));
      case .not:
        final value = of(source.left(node));
        return value == null ? null : !value;
      case final kind && (.both || .either):
        final left = of(source.left(node));
        if (left == null) return null;
        return left == (kind == .either) ? left : of(source.right(node));
      case .name || .property:
        final get = source.meant(node);
        return get is GetterElement &&
                (get.isStatic || get.enclosingElement is LibraryElement)
            ? _flagOf(get, depth)
            : null;
      default:
        return null;
    }
  }
}
