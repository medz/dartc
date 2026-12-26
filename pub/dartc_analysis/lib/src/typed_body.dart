import 'dart:typed_data';

import 'package:dartc_syntax/dartc_syntax.dart';

import 'ids.dart';
import 'locals.dart';
import 'lookup.dart';
import 'tables.dart';

enum MeaningKind() {
  none,

  /// A variable or a function of the body.
  local,

  /// A type parameter.
  variable,

  /// A declaration of a library, or a static member or a constructor.
  static,

  /// A member of the instance that the target is, or `this`.
  instance,
  extension,

  /// A member that is looked for by its name when the program runs.
  dynamicMember,
  field,
  call,

  /// The prefix of imports.
  prefix,
}

/// What a name means at one place.
extension type const Meaning(int bits) {
  static const none = Meaning(0);

  new of(MeaningKind kind, [int index = 0]) : this(index << 4 | kind.index);

  new member(Member member)
    : this.of(switch (member.kind) {
        .none => .none,
        .dynamicMember => .dynamicMember,
        .field => .field,
        .call => .call,
        .instance => .instance,
        .extension => .extension,
        .static => .static,
      }, member.id.index);

  MeaningKind get kind => MeaningKind.values[bits & 0xf];
  int get index => bits >> 4;

  DeclarationId get declaration => DeclarationId(index);
  VariableId get variable => VariableId(index);
  LocalId get local => LocalId(index);
}

/// What [TypedBody] knows of nodes.
enum _Column() {
  type,
  coerced,
  meaning,
  written,
  arguments,
  instantiation,
}

/// A [TypedBody] that is not finished.
final class _Open() {
  final columns = [for (final _ in _Column.values) NodeColumn()];
  final lists = Lists(16);
}

/// What was found out of the nodes of one body.
final class TypedBody() {
  _Open? _open = _Open();

  /// All of it once it is finished. There are many bodies, most of them small,
  /// so it is in one list: for each column where its nodes begin, and at
  /// [_ends] where the last ones end. Behind that are where the lists and the
  /// locals begin, the nodes of all columns in order, their numbers in the same
  /// order, the lists, and what declares each local.
  Uint32List _all = _none;
  static final _none = Uint32List(0);

  static final _ends = _Column.values.length;
  static final _header = _ends + 3;

  int _of(_Column column, Node node) {
    if (_open case final open?) return open.columns[column.index][node];
    final all = _all, wanted = node.index;
    final end = all[column.index + 1];
    var low = all[column.index], high = end;
    while (low < high) {
      final middle = low + high >> 1;
      all[middle] < wanted ? low = middle + 1 : high = middle;
    }
    if (low == end || all[low] != wanted) return 0;
    return all[low + all[_ends] - _header];
  }

  void _set(_Column column, Node node, int number) =>
      _open!.columns[column.index][node] = number;

  /// The numbers at a [place] in the lists.
  List<int> _listAt(int place) {
    if (_open case final open?) return open.lists.all(place);
    final at = _all[_ends + 1] + place;
    return Uint32List.sublistView(_all, at + 1, at + 1 + _all[at]);
  }

  /// Ends the search. What the names of the [locals] mean that no expression
  /// has, such as those behind which they are declared, goes with it.
  void finish([Locals? locals]) {
    locals?.each((node, local) {
      if (meaning(node) != Meaning.none) return;
      setMeaning(node, Meaning.of(.local, local.index));
    });
    final _Open(:columns, :lists) = _open!;
    var count = 0;
    for (final column in columns) {
      column.each((_, _) => count++);
    }
    final listed = _header + 2 * count, given = lists.numbers;
    final declared = listed + given.length;
    final nodes = locals?.nodes as List<int>? ?? const [];
    final all = _all = Uint32List(declared + nodes.length);
    var at = _header;
    for (final (i, column) in columns.indexed) {
      all[i] = at;
      column.each((node, number) {
        all[at] = node.index;
        all[at++ + count] = number;
      });
    }
    all
      ..[_ends] = at
      ..[_ends + 1] = listed
      ..[_ends + 2] = declared
      ..setAll(listed, given)
      ..setAll(declared, nodes);
    _open = null;
  }

  /// What declares [local]. If several nodes do, it is the first.
  Node nodeOf(LocalId local) => Node(_all[_all[_ends + 2] + local.index]);

  /// The type of an expression, or of the value that a pattern matches.
  TypeId type(Node node) => TypeId(_of(.type, node));
  void setType(Node node, TypeId type) => _set(.type, node, type.index);

  /// The type that the value of an expression gets where it is used, if that
  /// is another one. A pattern has the type that its class, its variable or its
  /// constant has.
  TypeId coerced(Node node) => TypeId(_of(.coerced, node));
  void setCoerced(Node node, TypeId type) => _set(.coerced, node, type.index);

  /// What a name, an operator or an index calls.
  Meaning meaning(Node node) => Meaning(_of(.meaning, node));
  void setMeaning(Node node, Meaning meaning) =>
      _set(.meaning, node, meaning.bits);

  /// What an assignment calls to set its target.
  Meaning written(Node target) => Meaning(_of(.written, target));
  void setWritten(Node target, Meaning meaning) =>
      _set(.written, target, meaning.bits);

  /// The type arguments of what a node calls or makes.
  List<TypeId> arguments(Node node) =>
      _listAt(_of(.arguments, node)) as List<TypeId>;
  void setArguments(Node node, List<TypeId> arguments) =>
      _set(.arguments, node, _open!.lists.add(arguments as List<int>));

  /// The type arguments that the generic function which an expression gives, or
  /// the method `call` of its value, gets because of where it is used.
  List<TypeId> instantiation(Node node) =>
      _listAt(_of(.instantiation, node)) as List<TypeId>;
  void setInstantiation(Node node, List<TypeId> arguments) =>
      _set(.instantiation, node, _open!.lists.add(arguments as List<int>));
}
