part of '../dartc_object.dart';

/// What the bytes of a section of an [InputObject] are for.
enum InputKind() {
  code,
  constants,

  /// Constants that hold addresses, which only the loader changes.
  readOnly,
  data,
}

/// Where an [InputReference] leads: `offset` bytes into `section` of its own
/// object, or to what some object calls `name`.
final class InputPlace(final int section, final int offset, final String name);

/// How an [InputReference] enters the bytes at its place.
enum InputReferenceKind() {
  call,

  /// The distance from the place, which an instruction adds.
  relative,

  /// The page of ARM64, and the distance from its start.
  page,
  pageOffset,

  /// The distance to a word that holds the address. The load of `indirectLoad`
  /// can become an instruction that computes the address.
  indirect,
  indirectLoad,
  indirectPage,
  indirectPageOffset,

  /// The address itself.
  address,
}

/// At `at` in its section, the address of `to` and `addend` more.
final class InputReference(
  final int at,
  final InputReferenceKind kind,
  final InputPlace to,
  final int addend,
);

/// A part of an [InputObject] that is used as a whole or not at all.
final class InputSection(
  final InputKind kind,
  final Uint8List bytes,
  final int zeroBytes,
  final int alignment,

  /// Reads the references, which costs nothing for a section without use.
  final List<InputReference> Function() references,
);

/// A definition that other objects can use.
final class InputSymbol(
  final int section,
  final int offset, {
  required final bool isWeak,

  /// The place for a variable that several objects can declare without a value.
  /// One of them gives it if nothing else defines the variable for good.
  final InputSection? shared,
}) {
  /// Whether linkers take this where [other] is known already.
  bool _replaces(InputSymbol other) {
    if (!isWeak || !other.isWeak) return other.isWeak;
    final (own, known) = (shared, other.shared);
    if (own == null || known == null) return own != null;
    return own.zeroBytes > known.zeroBytes || own.alignment > known.alignment;
  }
}

/// What a compiler for C made of one source, of a library called [name].
abstract interface class InputObject() {
  String get name;

  /// What it defines for others.
  Map<String, InputSymbol> get symbols;

  /// The names that it uses without needing them.
  Set<String> get optional;

  /// The [number]th section. Throws [ImageError] if it or the object has what
  /// no program can have yet.
  InputSection section(int number);
}

/// What the linker calls a function or variable that the system has for the code
/// of C, whose names so never meet those of the program.
const _imported = 'c:', _optional = 'c?', _section = 'c#';

/// The name by which the system knows the import [symbol].
String importedName(String symbol) =>
    symbol.startsWith(_imported) || symbol.startsWith(_optional)
    ? symbol.substring(_imported.length)
    : symbol;

/// Whether a program can start without the import [symbol].
bool isOptionalImport(String symbol) => symbol.startsWith(_optional);

/// A variable that the C library has under each of [names].
final class SystemVariable(final List<String> names, final int bytes);

/// One file with code of C. Once something looks into it, [_read] gives what
/// reads the object that defines each of its names.
final class InputLibrary(
  final String name,
  final Map<String, InputObject Function()> Function() _read,
) {
  late final Map<String, InputObject Function()> defining = _read();
  final _opened = <InputObject>{};
  final _symbols = <String, (InputObject, InputSymbol)>{};

  (InputObject, InputSymbol)? _find(String name) {
    if (_symbols[name] case final found?) return found;
    final object = defining[name]?.call();
    if (object != null && _opened.add(object)) _open(object);
    return _symbols[name];
  }

  void _open(InputObject object) {
    object.symbols.forEach((name, symbol) {
      if (_ofSystem.contains(name)) {
        throw ImageError(
          'not supported yet: ${object.name} replaces $name of the C library.',
        );
      }
      final other = _symbols[name];
      if (other == null) {
        _symbols[name] = (object, symbol);
      } else if (symbol._replaces(other.$2)) {
        // What was found before could be in use already.
        throw ImageError(
          'not supported yet: ${object.name} replaces $name of '
          '${other.$1.name}.',
        );
      } else if (!other.$2.isWeak && !symbol.isWeak) {
        throw ImageError(
          '${other.$1.name} and ${object.name} both define $name.',
        );
      }
    });
  }

  static const _ofSystem = {
    'malloc',
    'free',
    '__stack_chk_fail',
    '__stack_chk_guard',
  };
}

typedef _Taken = ({
  InputLibrary library,
  InputObject object,
  InputSection section,
  List<InputReference> references,
});

/// The sections that some functions of C need, chosen from all objects that
/// could define them. [_variables] has those of the C library by each of their
/// names, which code can address as if they were in the program.
final class InputLink(
  final List<InputLibrary> libraries,
  final Map<String, SystemVariable> _variables, {
  required final bool _isArm64,
}) {
  final _numbers = <InputObject, Map<int, int>>{};
  final _sections = <_Taken>[];
  final _roots = <String, (InputObject, InputSymbol)>{};

  /// What no object defines, and the first that needs it.
  final missing = <String, String>{};

  /// Whether the system may have something that the code uses.
  bool usesSystem = false;

  /// Takes the function or variable [name] of [owner] with what it needs. The
  /// program calls it [alias].
  void need(InputLibrary owner, String name, String alias) {
    if (_roots.containsKey(alias)) return;
    final (object, symbol) = _roots[alias] = owner._find(name)!;
    var next = _sections.length;
    _take(owner, object, symbol.section);
    for (; next < _sections.length; next++) {
      final (:library, :object, section: _, :references) = _sections[next];
      for (final InputReference(:to) in references) {
        if (to.name.isEmpty) {
          _take(library, object, to.section);
        } else if (_find(library, to.name) case (final owner, final found)?) {
          _take(owner, found.$1, found.$2.section);
        } else {
          usesSystem = true;
          if (object.optional.contains(to.name)) continue;
          _checkMissing(object, to.name);
          missing[to.name] ??= object.name;
        }
      }
    }
  }

  /// Linkers themselves add these to a program.
  void _checkMissing(InputObject object, String name) {
    const added = {'atexit', 'at_quick_exit', 'pthread_atfork', '__dso_handle'};
    if (added.contains(name)) {
      throw ImageError('not supported yet: $name, which ${object.name} uses.');
    }
    if (name.startsWith('__aarch64_')) {
      throw ImageError(
        '${object.name} needs $name of libgcc; compile it with '
        '-mno-outline-atomics.',
      );
    }
  }

  /// What [name] means in [library]: its own definition, or the only one of
  /// the others. Two copies of one library so stay apart.
  (InputLibrary, (InputObject, InputSymbol))? _find(
    InputLibrary library,
    String name,
  ) {
    if (library._find(name) case final own?) return (library, own);
    if (name.startsWith('__start_') || name.startsWith('__stop_')) {
      throw ImageError(
        'not supported yet: ${library.name} looks for its section by $name.',
      );
    }
    (InputLibrary, (InputObject, InputSymbol))? found;
    for (final other in libraries) {
      if (other == library) continue;
      final definition = other._find(name);
      if (definition == null) continue;
      if (found != null) {
        throw ImageError(
          '${library.name} needs $name, which both ${found.$1.name} and '
          '${other.name} define.',
        );
      }
      found = (other, definition);
    }
    return found;
  }

  void _take(InputLibrary library, InputObject object, int number) {
    (_numbers[object] ??= {}).putIfAbsent(number, () {
      final section = object.section(number);
      _sections.add((
        library: library,
        object: object,
        section: section,
        references: section.references(),
      ));
      return _sections.length - 1;
    });
  }

  String _named(InputObject object, int section) =>
      '$_section${_numbers[object]![section]!}';

  /// The address of [to] as a symbol with a distance from it.
  (String, int) _target(_Taken from, InputPlace to) {
    if (to.name.isEmpty) return (_named(from.object, to.section), to.offset);
    final found = _find(from.library, to.name);
    if (found == null) {
      final isMissing = missing.containsKey(to.name);
      return ('${isMissing ? _imported : _optional}${to.name}', 0);
    }
    final (_, (owner, symbol)) = found;
    return (_named(owner, symbol.section), symbol.offset);
  }

  /// All that was taken, as one object.
  NativeObject link() => _InputWriter(this).write();
}
