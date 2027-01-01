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

  /// The distance from the start of the image, in the format of Windows.
  inImage,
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
  final List<InputReference> Function() references, {

  /// What the format calls the section, if an image tells its place.
  final String? name,

  /// How the system finds the callers of its functions, where tables tell.
  final List<InputFrame> frames = const [],
});

/// The code of a function with a frame from [start] to [end] in its section.
/// How it was entered is at [entry], or [packed] in a word.
final class InputFrame(
  final int start,
  final int end,
  final InputPlace? entry,
  final int packed,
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

/// The start of an image of Windows.
const imageStart = 'c#image';

/// Where the system puts the address of the import [symbol] in the image.
String importSlot(String symbol) => 'c#slot.$symbol';

/// An object that only tells where the system has [symbol], in the words that
/// [InputLink] gets from a platform.
final class InputImport(
  @override final String name,
  final String symbol,
  final String place,
) implements InputObject {
  @override
  late final symbols = {symbol: InputSymbol(0, 0, isWeak: false)};
  @override
  Set<String> get optional => const {};
  @override
  InputSection section(int number) =>
      throw ImageError('$name has no code of $symbol.');
}

/// What the linker calls a function or variable that the system has for the code
/// of C, whose names so never meet those of the program.
const _imported = 'c:', _optional = 'c?', _section = 'c#';

/// Whether the code of C needs the import [symbol], not that of the program.
bool isInputImport(String symbol) => symbol.startsWith(_imported);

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
      if (object is! InputImport && _ofSystem.contains(name)) {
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
///
/// [_placeOf] gives the library of Windows with a function and its name there,
/// or null if it knows none. Other systems look for names in all libraries.
final class InputLink(
  final List<InputLibrary> libraries,
  final Map<String, SystemVariable> _variables, {
  required final bool _isArm64,
  final String? Function(String name)? _placeOf,
}) {
  final _numbers = <InputObject, Map<int, int>>{};
  final _sections = <_Taken>[];
  final _roots = <String, (InputObject, InputSymbol)>{};

  /// What the system has of all that is needed, by the names in the image.
  final imports = <String>{};

  /// What the code of each file uses that only the system may have.
  final ofSystem = <InputLibrary, Set<String>>{};

  /// Takes the function or variable [name] of [owner] with what it needs. The
  /// program calls it [alias].
  void need(InputLibrary owner, String name, String alias) {
    if (_roots.containsKey(alias)) return;
    final (object, symbol) = _roots[alias] = owner._find(name)!;
    var next = _sections.length;
    _take(owner, object, symbol.section);
    for (; next < _sections.length; next++) {
      final (:library, :object, :section, :references) = _sections[next];
      // Nothing refers to the description of a frame.
      for (final InputFrame(:entry) in section.frames) {
        if (entry != null) _take(library, object, entry.section);
      }
      for (final InputReference(:to) in references) {
        if (to.name.isEmpty) {
          _take(library, object, to.section);
          continue;
        }
        if (_isImage(to.name)) continue;
        switch (_find(library, to.name)) {
          case (_, (final InputImport import, _))?:
            (ofSystem[library] ??= {}).add(to.name);
            imports.add('$_imported${import.place}');
          case (final owner, (final object, final symbol))?:
            _take(owner, object, symbol.section);
          case null:
            (ofSystem[library] ??= {}).add(to.name);
            if (object.optional.contains(to.name)) continue;
            _checkMissing(object, to.name);
            imports.add(_importOf(to.name));
        }
      }
    }
  }

  /// Whether code of Microsoft's compiler means the start of the image.
  bool _isImage(String name) => _placeOf != null && name == '__ImageBase';

  String _importOf(String name) =>
      '$_imported${_placeOf == null ? name : _placeOf(name)}';

  /// Linkers themselves add some of these to a program.
  void _checkMissing(InputObject object, String name) {
    const added = {
      ...{'atexit', 'at_quick_exit', 'pthread_atfork', '__dso_handle'},
      ...{'_onexit', '_crt_atexit', '_crt_at_quick_exit'},
    };
    if (added.contains(name)) {
      throw ImageError('not supported yet: $name, which ${object.name} uses.');
    }
    if (name.startsWith('__aarch64_')) {
      throw ImageError(
        '${object.name} needs $name of libgcc; compile it with '
        '-mno-outline-atomics.',
      );
    }
    if (name == '__emutls_get_address') {
      throw ImageError(
        'not supported yet: thread-local variables in ${object.name}.',
      );
    }
    if (_placeOf != null && _placeOf(name) == null) {
      throw ImageError(
        '${object.name} needs $name, which nothing defines. If a library of '
        'Windows has it, add its import library as an asset too.',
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
      if (found case (_, (final InputImport first, _))?) {
        if (definition.$1 case InputImport(:final place)
            when place == first.place) {
          continue;
        }
      }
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
    if (_isImage(to.name)) return (imageStart, 0);
    final found = _find(from.library, to.name);
    if (found == null) {
      final import = _importOf(to.name);
      return (imports.contains(import) ? import : '$_optional${to.name}', 0);
    }
    final (_, (owner, symbol)) = found;
    return owner is InputImport
        ? ('$_imported${owner.place}', 0)
        : (_named(owner, symbol.section), symbol.offset);
  }

  /// All that was taken, as one object.
  NativeObject link() => _InputWriter(this).write();
}
