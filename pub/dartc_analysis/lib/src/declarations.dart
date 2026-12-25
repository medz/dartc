import 'package:dartc_syntax/dartc_syntax.dart';

import 'ids.dart';
import 'libraries.dart';
import 'tables.dart';

enum DeclarationKind() {
  none,
  library,

  // What has members.
  classLike,
  mixin,
  enumeration,
  extensionType,
  extension,

  alias,

  /// A function, a method, a getter, a setter or an operator.
  function,
  constructor,

  /// A variable of a library or a class.
  variable,

  /// A value of an enum.
  constant,

  /// The list of the values of an enum.
  enumValues;

  bool get isClass => index >= classLike.index && index <= extensionType.index;
  bool get hasMembers => index >= classLike.index && index <= extension.index;

  /// Whether expressions can be in it.
  bool get hasBody => index >= function.index && index <= constant.index;
}

/// What a name can mean to one that looks it up in a class or a library.
enum Slot() {
  /// To be read or called.
  get,

  /// To be assigned to.
  set,

  /// A constructor. Members that belong to instances can have its name.
  create,
}

/// All declarations outside of bodies, in columns. Those that others are in
/// come before these, which end with [endOf].
final class Declarations(final Names names, final List<Library> libraries) {
  final _kinds = Column();
  final _modifiers = Column();
  final _declared = Column();
  final _owners = Column();

  /// The library and the source in it.
  final _files = Column();
  final _nodes = Column();
  final _types = Column();
  final _ends = Column();
  int _length = 1;

  /// The declarations by their owners and keys.
  final _found = PairTable();

  /// What the list of the values of an enum is called.
  late final valuesName = names.add('values');

  int get length => _length;

  DeclarationKind kind(DeclarationId id) =>
      DeclarationKind.values[_kinds[id.index]];
  Modifiers modifiers(DeclarationId id) => Modifiers(_modifiers[id.index]);
  NameId name(DeclarationId id) => NameId(_declared[id.index]);

  /// The class or the library that a declaration is in.
  DeclarationId ownerOf(DeclarationId id) => DeclarationId(_owners[id.index]);

  Library libraryOf(DeclarationId id) => libraries[_files[id.index] >> 12];
  SourceFile fileOf(DeclarationId id) =>
      libraryOf(id).files[_files[id.index] & 0xfff];

  Node nodeOf(DeclarationId id) => Node(_nodes[id.index]);

  /// The type that a variable is declared with, if it is.
  Node typeOf(DeclarationId id) => Node(_types[id.index]);

  /// Whether the class [id] itself has no instances.
  bool isAbstractClass(DeclarationId id) =>
      kind(id) == .mixin || modifiers(id).has(Modifiers.abstract | .sealed);

  /// Whether the member [id] of a class has nothing to run.
  bool isAbstract(DeclarationId id) {
    if (modifiers(id).has(.external)) return false;
    if (kind(id) != .function) return modifiers(id).has(.abstract);
    final tree = fileOf(id).tree;
    final parts = FunctionParts(tree.rightPlace(nodeOf(id)));
    return tree.kind(parts.body(tree)) == .noBody;
  }

  /// The first number behind [id] that is not inside of it.
  int endOf(DeclarationId id) => _ends[id.index];

  /// What is directly inside of [id], in the order of the source.
  Iterable<DeclarationId> inside(DeclarationId id) sync* {
    final end = endOf(id);
    for (
      var next = DeclarationId(id.index + 1);
      next.index < end;
      next = DeclarationId(endOf(next))
    ) {
      yield next;
    }
  }

  /// Whether [id] is called with arguments, and not a getter or a setter.
  bool isMethod(DeclarationId id) =>
      kind(id) == .function && !modifiers(id).has(Modifiers.getter | .setter);

  bool isStatic(DeclarationId id) =>
      modifiers(id).has(.static) || !kind(ownerOf(id)).hasMembers;

  /// What a member or a declaration of a library is found by. A private name
  /// is another one in each library.
  int keyOf(NameId name, Library library, Slot slot) {
    final own = names.isPrivate(name)
        ? names.add('${names.text(name)}@${library.index}')
        : name;
    return own.index << 2 | slot.index;
  }

  DeclarationId find(DeclarationId owner, int key) =>
      DeclarationId(_found.of(owner.index, key));

  DeclarationId add(
    DeclarationKind kind,
    DeclarationId owner, {
    required int library,
    int file = 0,
    NameId name = .none,
    Node node = .none,
    Node type = .none,
    Modifiers modifiers = .none,
  }) {
    final id = _length++;
    _kinds[id] = kind.index;
    _modifiers[id] = modifiers.bits;
    _declared[id] = name.index;
    _owners[id] = owner.index;
    _files[id] = library << 12 | file;
    _nodes[id] = node.index;
    _types[id] = type.index;
    _ends[id] = _length;
    return DeclarationId(id);
  }

  /// Tells that all what is in [id] was added.
  void end(DeclarationId id) => _ends[id.index] = _length;

  /// Lets [id] be found, and fails if another declaration is there.
  void enter(DeclarationId id, Slot slot) {
    final declared = name(id), owner = ownerOf(id);
    final key = keyOf(declared, libraryOf(id), slot);
    final other = DeclarationId(_found.of(owner.index, key));
    if (other != .none) {
      // The static one is where the other can not be, if it is written.
      final isFirst =
          isStatic(other) && !isStatic(id) && kind(other) != .enumValues;
      final second = isFirst ? other : id;
      final text = names.text(declared);
      fail(second, "The name '$text' is already declared here.");
    }
    _found.set(owner.index, key, id.index);
  }

  Never fail(DeclarationId id, String message) =>
      fileOf(id).failAt(nodeOf(id), message);
}
