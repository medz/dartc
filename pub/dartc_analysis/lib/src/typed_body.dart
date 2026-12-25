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

/// What was found out of the nodes of one body.
final class TypedBody() {
  final _types = NodeColumn();
  final _coerced = NodeColumn();
  final _meanings = NodeColumn();
  final _written = NodeColumn();
  final _arguments = NodeColumn();
  final _instantiations = NodeColumn();
  final _lists = Lists(16);
  Uint32List _locals = Uint32List(0);

  /// Tells what the names of the [locals] mean that no expression has, such as
  /// those behind which they are declared.
  void addLocals(Locals locals) {
    _locals = .fromList(locals.nodes as List<int>);
    locals.each((node, local) {
      if (meaning(node) != Meaning.none) return;
      setMeaning(node, Meaning.of(.local, local.index));
    });
  }

  /// What declares [local]. If several nodes do, it is the first.
  Node nodeOf(LocalId local) => Node(_locals[local.index]);

  /// Gives back the room that is not used, when all is found out.
  void pack() {
    for (final column in [
      _types,
      _coerced,
      _meanings,
      _written,
      _arguments,
      _instantiations,
    ]) {
      column.pack();
    }
    _lists.pack();
  }

  /// The type of an expression, or of the value that a pattern matches.
  TypeId type(Node node) => TypeId(_types[node]);
  void setType(Node node, TypeId type) => _types[node] = type.index;

  /// The type that the value of an expression gets where it is used, if that
  /// is another one. A pattern has the type that its class, its variable or its
  /// constant has.
  TypeId coerced(Node node) => TypeId(_coerced[node]);
  void setCoerced(Node node, TypeId type) => _coerced[node] = type.index;

  /// What a name, an operator or an index calls.
  Meaning meaning(Node node) => Meaning(_meanings[node]);
  void setMeaning(Node node, Meaning meaning) => _meanings[node] = meaning.bits;

  /// What an assignment calls to set its target.
  Meaning written(Node target) => Meaning(_written[target]);
  void setWritten(Node target, Meaning meaning) =>
      _written[target] = meaning.bits;

  /// The type arguments of what a node calls or makes.
  List<TypeId> arguments(Node node) =>
      _lists.all(_arguments[node]) as List<TypeId>;
  void setArguments(Node node, List<TypeId> arguments) =>
      _arguments[node] = _lists.add(arguments as List<int>);

  /// The type arguments that the generic function which an expression gives, or
  /// the method `call` of its value, gets because of where it is used.
  List<TypeId> instantiation(Node node) =>
      _lists.all(_instantiations[node]) as List<TypeId>;
  void setInstantiation(Node node, List<TypeId> arguments) =>
      _instantiations[node] = _lists.add(arguments as List<int>);
}
