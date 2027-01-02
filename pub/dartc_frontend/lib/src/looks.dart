part of '../dartc_frontend.dart';

/// What the classes of the objects are like, with those above them. A class can
/// become another while its source stays the same, as with the type that a name
/// of another library stands for.
extension on LibraryMir {
  static String _nameOf(InterfaceElement e) => '${e.library.uri} ${e.name}';

  /// What each of them is like, by its library and name. Those that [old] has
  /// are still right outside of the libraries [touched].
  Map<String, Int64List> _looks(
    Map<String, Int64List> old,
    Set<String> touched,
  ) {
    final result = {
      for (final MapEntry(:key, :value) in old.entries)
        if (!touched.contains(key.split(' ').first)) key: value,
    };
    void take(InterfaceElement e) {
      if (!e.library.isInSdk) result[_nameOf(e)] ??= _lookOf(e);
    }

    for (final c in _objects.created) {
      take(c.shape.element);
      for (final type in c.shape.element.allSupertypes) {
        take(type.element);
      }
    }
    // Their values are what they stand for, which can be others of them.
    for (final l in libraries.own) {
      l.declarations.whereType<ExtensionTypeElement>().forEach(take);
    }
    return result;
  }

  /// A number for what [e] has above it and for its variables, and one for each
  /// of its members.
  Int64List _lookOf(InterfaceElement e) {
    final own = e.typeParameters;
    final above = [
      e.supertype,
      ...e.mixins,
      ...e.interfaces,
    ].map((t) => t?.erased.keyWithin(own));
    final variables = e.fields
        .where((f) => !f.isStatic || e is EnumElement)
        .map(_memberLook(own));
    return .fromList([
      _numberOf([...above, ...variables].join(',')),
      for (final look in e.members.map(_memberLook(own))) _numberOf(look),
    ]);
  }

  static String Function(Element) _memberLook(List<TypeParameterElement> own) =>
      (member) => switch (member) {
        // What it starts with is up to the constructors, unless it is late.
        FieldElement(:final name, :final type, :final isLate, :final isFinal) =>
          '$name:${member.isStatic} $isLate $isFinal ${isLate && member.hasInitializer} '
              '${member.isAbstract || member.isExternal} ${type.erased.keyWithin(own)}',
        ExecutableElement(:final name, :final type) =>
          '$name ${type.erased.keyWithin(own)}',
        _ => '',
      };

  /// How C holds the objects of the classes that are views of its memory, by the
  /// library and name of each. Others can have them in theirs.
  Map<String, int> get _layouts {
    final result = <String, int>{}, foreign = this.foreign;
    if (foreign == null) return result;
    for (final l in libraries.own) {
      for (final id in model.declarations.inside(l.file.id)) {
        if (model.declarations.kind(id) != .classLike) continue;
        final above = model.headers.superclassOf(ClassId(id.index));
        if (!const {
          'Struct',
          'Union',
          'AbiSpecificInteger',
        }.contains(model.headers.foreignName(above))) {
          continue;
        }
        final e = model.elementOf(id) as InterfaceElement;
        final own = foreign.storage(e.thisType);
        if (own == null) continue;
        result[_nameOf(e)] = _numberOf(
          [
            '${own.format} ${own.bytes}',
            for (final f in e.fields)
              if (!f.isStatic)
                if (foreign.field(f) case final field?)
                  '${f.name} ${field.offset} ${field.storage.format} '
                      '${field.bytes} ${field.dimensions}',
          ].join(','),
        );
      }
    }
    return result;
  }

  /// Tells [text] from others, the same in each process.
  static int _numberOf(String text) {
    var number = text.length;
    for (var i = 0; i < text.length; i++) {
      number = (number ^ text.codeUnitAt(i)) * 0x9e3779b97f4a7c15;
      number ^= number >>> 32;
    }
    return number;
  }

  /// Takes note of the classes of [touched] that are not as [old] says, and of
  /// the members that make them so.
  void _noteLooks(
    Map<String, Int64List> old,
    Set<String> touched,
    Set<String> names,
    Set<String> members,
    Set<String> classes,
  ) {
    for (final l in libraries.own) {
      if (!touched.contains('${l.uri}')) continue;
      for (final e in l.declarations.whereType<InterfaceElement>()) {
        final was = old[_nameOf(e)];
        if (was == null) continue;
        final now = _lookOf(e), before = was.toSet();
        if (now.first != was.first) classes.add(_nameOf(e));
        for (final (i, member) in e.members.indexed) {
          if (before.contains(now[i + 1])) continue;
          _noteMember('${l.uri}', e.name, member.name!, names, members);
        }
      }
    }
  }
}
