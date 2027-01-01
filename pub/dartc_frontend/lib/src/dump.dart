part of '../dartc_frontend.dart';

/// Probe: code follows from nothing but the outlines of other libraries.
bool _outline = true;
final _full = Platform.environment['DARTC_FULL'] != null;

/// Probe: what each tag stands for, in words that hold across programs.
final _tagNames = <int, String>{for (var i = 0; i < 6; i++) i: 'g$i'};

String _wordsOf(Object name) => switch (name) {
  InterfaceElement() => '${name.library.uri} ${name.name}',
  (final _Routine code, final _Kind? _, final DartType type) =>
    'fn ${declarationOf(code.element)} $type',
  InterfaceType() => name.objectShape.key,
  _ => '$name',
};

/// Only this library has bodies.
final _clock = Stopwatch();
int _lateTime = 0, _lateCount = 0, _systemTime = 0, _systemCount = 0;
int _bodyTime = 0, _bodyCount = 0;
final _only = Platform.environment['DARTC_ONLY'];
final _external = <Declaration>{};
final _closuresSeen = <_Target>{};

extension on LibraryMir {
  /// The code of the function objects that this library makes.
  List<Declaration> _closuresOf(String uri) {
    final found = <Declaration>[];
    for (final t in _closures.targets.toList()) {
      if (!_closuresSeen.add(t) || t.element is! LocalFunctionElement) continue;
      if (t.routine.declaration.library != uri) continue;
      final parameters = _Routine._parametersOf(t.element);
      final routine = t.routine.types.length == parameters.length
          ? t.routine
          : t.routine.of([
              ...t.routine.types,
              for (final p in parameters.skip(t.routine.types.length))
                ownTypes([p], shapesOf([p], [p.own.type])).single,
            ]);
      final limits = _limitsOf(routine);
      if (limits.skip(1).any((k) => k == null)) continue;
      found.add(
        _request(routine, [
          _Functions([t]),
          for (final k in limits.skip(1)) k!,
        ]),
      );
    }
    return found;
  }

  /// Everything that [uri] declares, for the kinds of its declaration.
  List<Declaration> _allOf(String uri) {
    final library = [
      ...libraries.own,
      ...libraries.standard,
    ].where((l) => '${l.uri}' == uri).firstOrNull;
    if (library == null) return const [];
    final found = <Declaration>[];
    void add(ExecutableElement e) {
      if (e.isExternal ||
          e is ConstructorElement && e.enclosingElement is EnumElement ||
          e is! PropertyAccessorElement &&
              e.body.isNone &&
              e is! ConstructorElement) {
        return;
      }
      _Field? place;
      if (e case PropertyAccessorElement(:final variable?)) {
        if (!(_nonlocal(variable) || variable.isLate)) return;
        if (!_nonlocal(variable)) {
          final owner = e.enclosingElement;
          if (owner is! ClassElement || owner.typeParameters.isNotEmpty) return;
          place = _objects
              .plainAt(owner)
              .fields[_FieldOf(variable as FieldElement)];
          if (place == null) return;
        }
        if (variable.isConst) return;
      } else if (e is PropertyAccessorElement && e.body.isNone) {
        return;
      }
      final parameters = _Routine._parametersOf(e);
      final own = [for (final p in parameters) p.own.type];
      final routine = _Routine(
        e,
        ownTypes(parameters, shapesOf(parameters, own)),
        place: place,
      );
      for (final r in [
        routine,
        if (e is ConstructorElement && !e.isFactory && _hasStatements(e))
          routine.body,
      ]) {
        try {
          if (!_supports(r)) continue;
          final limits = _limitsOf(r);
          if (limits.any((k) => k == null)) continue;
          found.add(_request(r, [for (final k in limits) k!]));
        } on _OutsideSlice {
          continue;
        }
      }
    }

    void any(Element m) {
      if (m is ExecutableElement) add(m);
      if (m is PropertyInducingElement && m is! FormalParameterElement) {
        add(m.getter);
        if (m.setter case final s?) add(s);
      }
    }

    for (final e in [
      ...library.classes,
      ...library.enums,
      ...library.mixins,
      ...library.extensions,
      ...library.declarations.whereType<ExtensionTypeElement>(),
    ]) {
      e.members.forEach(any);
      if (e is ClassElement && e.constructors.isEmpty) {
        // A class without a constructor has one all the same.
        if (e.getConstructor('new') case final made?) any(made);
      }
    }
    library.declarations.forEach(any);
    return found;
  }
}

final _dumpPath = Platform.environment['DARTC_DUMP'];
final _dumpText = Platform.environment['DARTC_DUMP_TEXT'];

/// Writes a line for each function: what made it, its name and a digest of its
/// code, with names in place of all numbers that only the program settles.
final class _Dump(final LibraryMir m) {
  final _constants = <String, String>{}, _ops = <int, String>{};
  final _tables = <Declaration, TableOp<Object>>{};

  String tag(int? t) => t == null
      ? '-'
      : _tagNames[t] ??
            (_tagNames[t - 1] == null ? 'tag?$t' : 'after ${_tagNames[t - 1]}');

  final _open = <String>{};
  late final _reserved = {
    for (final MapEntry(key: (tag, key), :value) in m._constants._keys.entries)
      if (tag == -1) value: key,
  };
  late final _instances = {for (final i in m._constantInstances) i.symbol: i};

  String constant(String s) => _constants[s] ??= () {
    if (!_open.add(s)) return 'loop';
    if (_reserved[s] case final key?) return 'T($key)';
    final c = m._constants.data[s];
    if (c == null) return 'missing';
    final own = _instances[s];
    final fields = own == null ? c.fields : c.fields.take(own.size);
    final r =
        'C(${tag(c.tag)} ${c.text} ${[for (final f in fields) f.reference == null ? '${f.bits}' : constant(f.reference!)].join(',')} ${own?.types.map((t) => t.key)})';
    return r.length > 200 ? 'C#${_digest(r)}' : r;
  }();

  String name(Declaration d) => switch (d.library) {
    'dartc:constants' => 'made',
    'dartc:asset' => 'asset',
    _ => '$d',
  };

  String signature(CallSignature s) => '${m._signatureText(s)}';

  String op(MirOp o) => switch (o) {
    _TagNumber(:final value, :final from) =>
      'tag ${tag(value)}${from == 0 ? '' : ' - ${tag(from)}'}',
    _SoleBox(:final _keys) => 'sole $_keys',
    IntLiteral(:final value) => 'int $value',
    ConstantReference(:final symbol) => 'const ${constant(symbol)}',
    NewInstance(
      :final classTag,
      :final fields,
      :final storage,
      :final traced,
    ) =>
      'new ${tag(classTag)} $fields ${storage.index} $traced',
    NewChain(:final classTag, :final link, :final values) =>
      'chain ${tag(classTag)} $link $values',
    ClassTag(:final usual) => 'class ${tag(usual)}',
    FunctionReference(:final target) => 'ref ${name(target)}',
    SelectedFunction(:final table) =>
      'select ${table.library == 'dartc:tables' ? this.table(table) : name(table)}',
    SelectedConstant(:final table) =>
      'pick ${table.library == 'dartc:tables' ? this.table(table) : name(table)}',
    TableOp<Object>() => 'table',
    Invoke(:final signature) => 'invoke ${this.signature(signature)}',
    Activate(:final target, :final classTag) =>
      'activate ${name(target)} ${tag(classTag)}',
    Suspend(:final toOne) => 'suspend $toOne',
    StaticCall(
      :final target,
      :final signature,
      :final classTag,
      :final fails,
    ) =>
      'call ${name(target)} ${this.signature(signature)} ${tag(classTag)} $fails',
    NewByteList o => 'bytes ${tag(o.classTag)} ${o.storage.index} ${o.cleared}',
    NewArray o => 'array ${tag(o.classTag)} ${o.reference} ${o.cleared}',
    GrowArray o => 'grow ${tag(o.classTag)} ${o.bytes}',
    _ => '${o.form}',
  };

  String table(Declaration id) {
    final t = _tables[id];
    return t == null ? '?' : 'by tag of ${t.places.length}';
  }

  void write() {
    final out = StringBuffer(),
        text = _dumpText == null ? null : StringBuffer();
    m._tables.forEach((t, id) => _tables[id] = t);
    final operations = m._packs.operations;
    void all(String kind, Declaration id, BuiltFunction? body) {
      if (body == null) return;
      final f = body.code.open(operations),
          b = StringBuffer(signature(f.signature));
      for (final block in f.blocks) {
        b.write(
          '\n b${block.id.index}(${[for (final p in block.parameters) p.index].join(',')})${block.cold ? ' cold' : ''}',
        );
        for (final (id, o) in block.definitions) {
          b.write(
            '\n  ${id.index} = ${op(o)} ${[for (final v in o.inputs) v.index].join(',')}',
          );
        }
        final e = block.end;
        b.write(
          '\n  ${e.runtimeType} ${[for (final v in e.inputs) v.index].join(',')} -> ${[for (final x in e.edges) '${x.block.index}:${x.arguments.length}'].join(',')}',
        );
      }
      final s = '$b';
      var h = 0xcbf29ce484222;
      for (var i = 0; i < s.length; i++) {
        h = (h ^ s.codeUnitAt(i)) * 0x100000001b3;
      }
      out.writeln(
        '$kind\t${id.library}\t${name(id)}\t${h.toRadixString(16)}\t${f.blocks.fold(0, (n, x) => n + x.definitions.length)}',
      );
      if (text != null && s.length < 20000)
        text.writeln('#### $kind ${name(id)}\n$s');
    }

    for (final i in m._instances.values) {
      if (i.body != null) all('f', i.id, i.body);
    }
    for (final d in m._deferred.values) {
      all('late', d.id, d.body);
    }
    for (final id in _external) {
      out.writeln('x\t${id.library}\t${name(id)}\t0\t0');
    }
    for (final MapEntry(:key, :value) in m._refusals.entries) {
      final (line, _) = m.model.lineOf(
        value.source.file,
        value.source.tree.start(value.node),
      );
      out.writeln('r\t${key.library}\t${name(key)}\t$line\t0');
    }
    File(_dumpPath!).writeAsStringSync('$out');
    if (text != null) File(_dumpText!).writeAsStringSync('$text');
    exit(0);
  }
}

extension on LibraryMir {
  String _signatureText(CallSignature s) =>
      'd${s.doubles.join(',')} r${s.references.join(',')} ${s.returnsDouble} ${s.returnsReference} ${[for (final l in s.resultLanes) l.name].join(',')}';
}

String _digest(String s) {
  var h = 0xcbf29ce484222;
  for (var i = 0; i < s.length; i++) {
    h = (h ^ s.codeUnitAt(i)) * 0x100000001b3;
  }
  return h.toRadixString(16);
}
