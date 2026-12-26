import 'dart:io';

import 'package:dartc_analysis/dartc_analysis.dart';
import 'package:test/test.dart';

import 'support/disk.dart';
import 'support/program.dart';

final _checkout = Directory.current.uri.resolve('../../');
final _program = AnalyzedProgram(
  DiskSources(_checkout),
  _checkout.resolve('test/analysis/types.dart'),
);
final _types = _program.types;
final _headers = _program.headers;
final _subtypes = _headers.algebra.subtypes;

DeclarationId _find(String name) => _program.scopes.find(
  _program.libraries.root.files.first,
  _program.names.add(name),
);

/// The types of the fields of the record that a variable has.
List<TypeId> _typesOf(String name) {
  final record = _program.members.typeOf(_find(name));
  return [
    for (var i = 0; i < _types.positionalFields(record); i++)
      _types.typeAt(record, i),
  ];
}

String _text(TypeId type) => _program.texts.of(type);

void main() {
  group('subtypes', _testSubtypes);
  group('new types', _testNewTypes);

  test('types that are the same have one number', () {
    final [first, second] = _typesOf('same');
    expect(first, second);
    final [third, fourth] = _typesOf('different');
    expect(third, isNot(fourth));
  });
}

void _testSubtypes() {
  // In each variable, a type is a subtype of the next one, but not the other
  // way around.
  for (final name in ['chain', 'functions', 'records', 'generic']) {
    test('$name is in the order of subtypes', () {
      final all = _typesOf(name);
      for (var i = 0; i < all.length; i++) {
        for (var j = 0; j < all.length; j++) {
          expect(
            _subtypes.isSubtype(all[i], all[j]),
            i <= j,
            reason: '${_text(all[i])} below ${_text(all[j])}',
          );
        }
      }
    });
  }

  test('unrelated types are no subtypes', () {
    final all = _typesOf('unrelated');
    for (final a in all) {
      for (final b in all.where((b) => b != a)) {
        final reason = '${_text(a)} below ${_text(b)}';
        expect(_subtypes.isSubtype(a, b), isFalse, reason: reason);
      }
    }
  });

  test('type parameters are below their bounds', () {
    final (first, _) = _headers.variablesOf(_find('Bounded'));
    final variable = _types.variable(first);
    final [bound, above, other] = _typesOf('bounds');
    expect(_subtypes.isSubtype(variable, bound), isTrue);
    expect(_subtypes.isSubtype(variable, above), isTrue);
    expect(_subtypes.isSubtype(variable, other), isFalse);
    expect(_subtypes.isSubtype(bound, variable), isFalse);
    final promoted = _types.promoted(first, other);
    expect(_subtypes.isSubtype(promoted, variable), isTrue);
    expect(_subtypes.isSubtype(promoted, other), isTrue);
    expect(_types.substitute(promoted, first, [above]), above);
  });
}

void _testNewTypes() {
  test('normal forms are written once', () {
    final canonical = _headers.algebra.canonical;
    final all = _typesOf('toNormalize');
    expect(
      [for (final type in all) _text(canonical.normalize(type))],
      [
        'Future<Never>',
        'Future<Null>?',
        'dynamic',
        'Object',
        'FutureOr<int?>',
        'List<FutureOr<int?>>',
      ],
    );
  });

  test('types within types are compared once', () {
    final object = _program.headers.objectOrNull;
    for (final around in <TypeId Function(TypeId)>[
      (type) => _types.record([type, type]),
      (type) => _types.function(type, positional: [type]),
      (type) => _types.function(type, bounds: [object], positional: [type]),
      _types.futureOr,
    ]) {
      var (a, b) = (TypeId.nullType, TypeId.never);
      for (var i = 0; i < 60; i++) {
        a = around(a);
        b = around(b);
      }
      _subtypes.isSubtype(a, b);
      _subtypes.isSubtype(b, a);
    }
  });

  test('type arguments take the place of type parameters', () {
    final id = _find('Bounded');
    final (first, _) = _headers.variablesOf(id);
    final method = _program.declarations.find(
      id,
      _program.declarations.keyOf(
        _program.names.add('method'),
        _program.libraries.root,
        .get,
      ),
    );
    final type = _program.members.typeOf(method);
    final [bound, _, _] = _typesOf('bounds');
    expect(
      _text(type),
      'Map<A, List<T>> Function<A extends T>(A, B Function<B extends A>(B, T))',
    );
    final replaced = _types.substitute(type, first, [bound]);
    expect(
      _text(replaced),
      'Map<A, List<num>> Function<A extends num>'
      '(A, B Function<B extends A>(B, num))',
    );
    expect(
      _text(_types.instantiate(replaced, [TypeId.never])),
      'Map<Never, List<num>> Function(Never, A Function<A extends Never>'
      '(A, num))',
    );
  });
}
