part of '../parser.dart';

/// How tightly the operators with two operands bind.
enum _Level() {
  none,
  ifNull,
  either,
  both,
  equality,
  relation,
  or,
  xor,
  and,
  shift,
  sum,
  product;

  /// Whether an operator of this level cannot follow another one.
  bool get isSingle => this == equality || this == relation;
}

final _levels = <Token, (_Level, Kind)>{
  .ifNull: (.ifNull, .ifNull),
  .either: (.either, .either),
  .both: (.both, .both),
  .equal: (.equality, .equal),
  .notEqual: (.equality, .notEqual),
  .less: (.relation, .less),
  .lessEqual: (.relation, .lessEqual),
  .isWord: (.relation, .isType),
  .asWord: (.relation, .asType),
  .or: (.or, .or),
  .xor: (.xor, .xor),
  .and: (.and, .and),
  .shiftLeft: (.shift, .shiftLeft),
  .plus: (.sum, .add),
  .minus: (.sum, .subtract),
  .star: (.product, .multiply),
  .slash: (.product, .divide),
  .percent: (.product, .modulo),
  .divide: (.product, .truncatingDivide),
};

/// The levels and the kinds of nodes of the operators by their tokens.
final List<_Level> _levelOf = [
  for (final token in Token.values) _levels[token]?.$1 ?? .none,
];
final List<Kind> _operatorOf = [
  for (final token in Token.values) _levels[token]?.$2 ?? .none,
];

final _assignments = <Token, Kind>{
  .assign: .assign,
  .ifNullAssign: .assignIfNull,
  .orAssign: .assignOr,
  .xorAssign: .assignXor,
  .andAssign: .assignAnd,
  .shiftLeftAssign: .assignShiftLeft,
  .plusAssign: .assignAdd,
  .minusAssign: .assignSubtract,
  .starAssign: .assignMultiply,
  .slashAssign: .assignDivide,
  .percentAssign: .assignModulo,
  .divideAssign: .assignTruncatingDivide,
};

final List<Kind> _assignmentOf = [
  for (final token in Token.values) _assignments[token] ?? .none,
];

extension on Parser {
  /// The number of tokens of the operator that starts with the `>` at [at], and
  /// the one that ends with `=` counts it.
  int _greaterLength(int at) {
    var count = 1;
    while (count < 3 && _kindAt(at + count) == .greater && _isNext(at, count)) {
      count++;
    }
    final isAssigned = _kindAt(at + count) == .assign && _isNext(at, count);
    return isAssigned ? count + 1 : count;
  }

  bool _isNext(int at, int count) =>
      _tokens.start(at + count) == _tokens.start(at) + count;

  _Level get _level {
    if (_kind != .greater) return _levelOf[_kind.index];
    final length = _greaterLength(_at);
    if (_kindAt(_at + length - 1) == .assign) {
      return length == 2 ? .relation : .none;
    }
    return length == 1 ? .relation : .shift;
  }

  /// Steps over the operator that is next.
  Kind _operator() {
    if (_kind != .greater) {
      final kind = _operatorOf[_kind.index];
      _advance();
      return kind;
    }
    final length = _greaterLength(_at);
    final isEqual = _kindAt(_at + length - 1) == .assign;
    _goTo(_at + length);
    if (isEqual) return .greaterEqual;
    return switch (length) {
      1 => .greater,
      2 => .shiftRight,
      _ => .shiftRightUnsigned,
    };
  }

  /// Steps over the assignment that is next, or returns [Kind.none].
  Kind _assignment() {
    if (_kind != .greater) {
      final kind = _assignmentOf[_kind.index];
      if (kind != .none) _advance();
      return kind;
    }
    final length = _greaterLength(_at);
    if (length < 3 || _kindAt(_at + length - 1) != .assign) return .none;
    _goTo(_at + length);
    return length == 3 ? .assignShiftRight : .assignShiftRightUnsigned;
  }

  /// The name that an operator is declared by.
  NameId _operatorName() {
    final start = _at;
    if (_kind == .greater) {
      final length = _greaterLength(_at);
      final isEqual = _kindAt(_at + length - 1) == .assign;
      if (isEqual && length > 2) _fail('No such operator can be declared.');
      _goTo(_at + length);
      return _names.add(isEqual ? '>=' : '>' * length);
    }
    _advance();
    switch (_tokens.kind(start)) {
      case .openBracket:
        _expect(.closeBracket);
        return _kind == .assign && _isNext(_at - 1, 1)
            ? _indexSet()
            : NameId.indexGet;
      case .tilde || .equal || .less || .lessEqual || .or || .xor || .and:
      case .shiftLeft || .plus || .minus || .star || .slash || .percent:
      case .divide:
        return _names.add(_tokens.kind(start).text);
      default:
        _fail('No such operator can be declared.', _tokens.start(start));
    }
  }

  NameId _indexSet() {
    _advance();
    return .indexSet;
  }
}
