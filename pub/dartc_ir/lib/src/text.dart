part of '../mir.dart';

/// Strings, and the command's arguments. Neither ever changes.
sealed class TextOp() extends MirOp {
  @override
  TextOp withInputs(ValueId Function(ValueId) use) => switch (this) {
    StringLiteral() => this,
    IntToString o => IntToString(use(o.value)),
    IntegerText o => IntegerText(o.literals, o.values.map(use)),
    StringLength o => StringLength(use(o.value), o.wideTag),
    StringUnit o => StringUnit(use(o.value), use(o.index), o.wideTag),
    JoinStrings o => JoinStrings(o.values.map(use), o.tags),
    WriteString o => WriteString(use(o.value), error: o.error),
  };

  @override
  Object get form => switch (this) {
    StringLiteral(:final text) => (StringLiteral, text),
    IntToString() => IntToString,
    IntegerText() => this,
    StringLength(:final wideTag) => (StringLength, wideTag),
    StringUnit(:final wideTag) => (StringUnit, wideTag),
    JoinStrings(:final tags) => (JoinStrings, tags),
    WriteString(:final error) => (WriteString, error),
  };

  @override
  Effects get effects => switch (this) {
    JoinStrings(:final tags) => .allocation([
      (tag: tags.narrow, fields: 0, stride: 1),
      (tag: tags.wide, fields: 0, stride: 1),
    ]),
    WriteString() => const Effects(writes: [.output], collects: true),
    IntToString() || IntegerText() => .local,
    StringLiteral() || StringLength() || StringUnit() => .none,
  };

  @override
  List<Declaration> get callees => switch (this) {
    WriteString(:final target) => [stringUtf8, target],
    _ => const [],
  };
}

final class StringLiteral(final String text) extends TextOp;

/// Converts a native Dart integer to its decimal string.
final class IntToString(final ValueId value) extends TextOp;

/// Literal text before, between and after decimal integers.
/// Like IntToString the result is borrowed from the caller's frame.
final class IntegerText(Iterable<String> literals, Iterable<ValueId> values)
    extends TextOp {
  final List<String> literals = .unmodifiable(literals);
  final List<ValueId> values = .unmodifiable(values);
}

/// Length and checked reads count UTF-16 units, including lone surrogates.
final class StringLength(final ValueId value, final int wideTag) extends TextOp;

final class StringUnit(
  final ValueId value,
  final ValueId index,
  final int wideTag,
) extends TextOp;

/// A new immutable String containing the UTF-16 units of each input.
/// Keep the parts separate until their last observer is known.
final class JoinStrings(Iterable<ValueId> values, final GeneralTags tags)
    extends TextOp {
  final List<ValueId> values = .unmodifiable(values);
}

/// Write a managed String. The borrowed UTF-8 view cannot leave this operation.
final class WriteString(final ValueId value, {final bool error = false})
    extends TextOp {
  Declaration get target => error ? commandError : consoleLine;
}
