import 'package:dartc_syntax/dartc_syntax.dart';

import 'algebra.dart';
import 'constraints.dart';
import 'declarations.dart';
import 'exhaustiveness.dart';
import 'failure.dart';
import 'flow.dart';
import 'ids.dart';
import 'libraries.dart';
import 'locals.dart';
import 'lookup.dart';
import 'numbers.dart';
import 'program.dart';
import 'rewriting.dart';
import 'subtypes.dart';
import 'spaces.dart';
import 'type_reader.dart';
import 'typed_body.dart';
import 'types.dart';

part 'inference/annotations.dart';
part 'inference/assignments.dart';
part 'inference/calls.dart';
part 'inference/collections.dart';
part 'inference/constructors.dart';
part 'inference/coverage.dart';
part 'inference/expressions.dart';
part 'inference/functions.dart';
part 'inference/loops.dart';
part 'inference/members.dart';
part 'inference/names.dart';
part 'inference/operators.dart';
part 'inference/pattern_variables.dart';
part 'inference/patterns.dart';
part 'inference/returns.dart';
part 'inference/selectors.dart';
part 'inference/statements.dart';
part 'inference/switches.dart';

/// What is known where a question is asked, and for both answers.
typedef _Answer = ({FlowState at, FlowState ifTrue, FlowState ifFalse});

/// Finds the types of all expressions in one member. Each is looked at once:
/// what is around it says which type is wanted, and it tells which one it has.
/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/resources/type-system/inference.md#L997-L1032)
final class Inference(
  final Program _program,

  /// The function, the constructor, the variable or the value of an enum that
  /// is looked at, or what annotations are directly in.
  final DeclarationId _owner, {
  final SourceFile? _source,

  /// The statements that a failure was found in before, to find those behind
  /// them.
  final Set<Node> _skipped = const {},
}) {
  late final SourceFile _file = _source ?? _declarations.fileOf(_owner);
  late final Library _library = _declarations.libraryOf(_owner);
  late final TypeReader _reader = _program.headers.readerOf(
    _owner,
    source: _file,
    see: (node, id, arguments) {
      if (!_program.bounds.isWell(id, arguments)) {
        _fail(node, _outOfBounds);
      }
    },
  );
  static const _noValue = 'a void value cannot be used';
  static const _outOfBounds = 'type argument does not match its bound';
  late final Tree _tree = _file.tree;

  Declarations get _declarations => _program.declarations;
  Names get _names => _program.names;
  Types get _types => _program.types;
  Algebra get _algebra => _program.algebra;
  Subtypes get _subtypes => _algebra.subtypes;

  void _setArguments(Node node, List<TypeId> arguments) {
    _reader.refuseGeneric(node, arguments);
    body.setArguments(node, arguments);
  }

  Constraints _constraints(VariableId first, int count) => Constraints(
    _algebra,
    first,
    count,
    learnsFromBounds: _tree.version.infersFromBounds,
  );

  final body = TypedBody();

  /// The innermost statement in which this failed.
  Node failed = .none;

  final _locals = Locals();
  late final _binder = LocalBinder(_tree, _locals, source: _file.uri);
  late final _flow = Flow(_algebra, _locals);
  late final _exhaustiveness = Exhaustiveness(_program, _library);

  /// The slot of the last expression, if its value is one that has a slot.
  int _slot = Flow.noSlot;

  /// The function that is being looked at, and where jumps go to.
  late _Function _function;
  _Jumps? _jumps;

  /// What is known where the null comes from that ends a chain of selectors
  /// early.
  FlowState? _shorted;

  /// The type that names the class of a `.name`.
  TypeId _shorthandContext = TypeId.unknown;

  /// The type of what the next `.name` is compared with.
  TypeId? _comparedWith;

  /// What the values of variables tell, by their numbers.
  final _conditions = <int, _Answer>{};

  /// The variables that only some of the cases before the same statements have.
  final _unshared = <LocalId>{};

  /// The functions around without a type for what they return, which their
  /// bodies are to tell.
  final _unfinished = <LocalId>{};

  /// The number that has a minus in front of it.
  Node _negated = Node.none;

  /// An expression whose value nobody uses.
  Node _unused = Node.none;

  /// The types of what the sections of cascades around are applied to.
  final _cascades = <_Cascade>[];

  /// Whether the expressions are parts of a constant.
  late bool _isConstant =
      _declarations.kind(_owner) == .constant ||
      _declarations.kind(_owner) == .variable &&
          _declarations.modifiers(_owner).has(.isConst);

  /// What is known where a pattern did not match, and whether the names in one
  /// are those of variables to be set.
  FlowState? _missed;
  bool _assigns = false;

  /// Whether `final` is in front of the whole pattern.
  bool _declaresFinal = false;

  Never _fail(Node node, String message) => _file.failAt(node, message);

  String _text(TypeId type) => _program.texts.of(type);

  TypeId _core(String name, [List<TypeId> arguments = const []]) =>
      _types.interface(_program.coreClass(name), arguments);

  late final TypeId _bool = _core('bool');
  late final TypeId _int = _core('int');
  late final TypeId _double = _core('double');
  late final TypeId _num = _core('num');
  late final TypeId _string = _core('String');

  /// Whether there is an instance that the names of its members can mean.
  late bool _hasThis =
      !_declarations.isStatic(_owner) &&
      switch (_declarations.kind(_owner)) {
        .function => true,
        .variable => _declarations.modifiers(_owner).has(.late),
        _ => false,
      };

  /// The type of `this`.
  late final TypeId _thisType = () {
    final owner = _declarations.ownerOf(_owner);
    return _declarations.kind(owner) == .extension
        ? _program.headers.extendedBy(owner)
        : _program.headers.thisType(owner);
  }();

  TypeId _future(TypeId type) =>
      _types.interface(_program.headers.future, [type]);

  /// The type arguments that a value of [type] has as one of [superclass], or
  /// null if it is none.
  List<TypeId>? _argumentsAs(TypeId type, ClassId superclass) {
    final known = _program.lookup.interfaceOf(type);
    if (_types.kind(known) != .interface) return null;
    final above = _program.headers.supertypeOf(known, superclass);
    return above == TypeId.none ? null : _types.arguments(above);
  }
}

/// What the sections of a cascade are applied to.
final class const _Cascade(final TypeId type, final int slot);
