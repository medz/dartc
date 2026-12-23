import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';

/// Public libraries each compiler package can use. A trailing slash names a
/// namespace of public libraries. Keep this in step with ARCHITECTURE.md.
const _imports = <String, Set<String>>{
  'dartc': {'code_assets/code_assets.dart', 'hooks/hooks.dart'},
  'dartc_aarch64': {
    'dartc_ir/lir.dart',
    'dartc_ir/ssa.dart',
    'dartc_isa/allocation.dart',
    'dartc_isa/dartc_isa.dart',
    'dartc_isa/moves.dart',
    'dartc_object/dartc_object.dart',
  },
  'dartc_assets': {},
  'dartc_command': {
    'dartc/compiler_api.dart',
    'dartc_driver/dartc_driver.dart',
    'dartc_sources/dartc_sources.dart',
  },
  'dartc_driver': {
    'analyzer/dart/',
    'dartc/compiler_api.dart',
    'dartc_aarch64/assembler.dart',
    'dartc_aarch64/dartc_aarch64.dart',
    'dartc_assets/dartc_assets.dart',
    'dartc_ffi/dartc_ffi.dart',
    'dartc_frontend/dartc_frontend.dart',
    'dartc_hooks/dartc_hooks.dart',
    'dartc_ir/lir.dart',
    'dartc_ir/mir.dart',
    'dartc_ir/ssa.dart',
    'dartc_ir/verify.dart',
    'dartc_ir/word_builder.dart',
    'dartc_isa/allocation.dart',
    'dartc_isa/dartc_isa.dart',
    'dartc_linux/dartc_linux.dart',
    'dartc_lowering/dartc_lowering.dart',
    'dartc_macos/dartc_macos.dart',
    'dartc_object/coff.dart',
    'dartc_object/dartc_object.dart',
    'dartc_object/elf.dart',
    'dartc_object/macho_archive.dart',
    'dartc_optimize/dartc_optimize.dart',
    'dartc_runtime/dartc_runtime.dart',
    'dartc_sources/dartc_sources.dart',
    'dartc_windows/dartc_windows.dart',
    'dartc_x86_64/dartc_x86_64.dart',
  },
  'dartc_ffi': {'analyzer/dart/', 'dartc/compiler_api.dart'},
  'dartc_frontend': {
    'analyzer/dart/',
    'dartc_ir/mir.dart',
    'dartc_ir/ssa.dart',
    'dartc_sources/types.dart',
  },
  'dartc_hooks': {
    'code_assets/code_assets.dart',
    'crypto/crypto.dart',
    'dartc_assets/dartc_assets.dart',
    'hooks/hooks.dart',
    'logging/logging.dart',
    'yaml/yaml.dart',
  },
  'dartc_ir': {},
  'dartc_isa': {
    'dartc_ir/lir.dart',
    'dartc_ir/ssa.dart',
    'dartc_object/dartc_object.dart',
  },
  'dartc_libraries': {'analyzer/dart/', 'analyzer/diagnostic/diagnostic.dart'},
  'dartc_linker': {'dartc_object/dartc_object.dart'},
  'dartc_linux': {
    'dartc_aarch64/assembler.dart',
    'dartc_x86_64/dartc_x86_64.dart',
    'dartc_aarch64/dartc_aarch64.dart',
    'dartc_isa/dartc_isa.dart',
    'dartc_linker/dartc_linker.dart',
    'dartc_object/bytes.dart',
    'dartc_object/dartc_object.dart',
    'dartc_object/elf.dart',
  },
  'dartc_lowering': {
    'dartc_ir/lir.dart',
    'dartc_ir/mir.dart',
    'dartc_ir/ssa.dart',
    'dartc_runtime/dartc_runtime.dart',
  },
  'dartc_macos': {
    'crypto/crypto.dart',
    'dartc_aarch64/dartc_aarch64.dart',
    'dartc_linker/dartc_linker.dart',
    'dartc_object/bytes.dart',
    'dartc_object/dartc_object.dart',
    'dartc_object/macho_symbols.dart',
    'dartc_x86_64/dartc_x86_64.dart',
  },
  'dartc_object': {'crypto/crypto.dart'},
  'dartc_optimize': {'dartc_ir/mir.dart', 'dartc_ir/ssa.dart'},
  'dartc_runtime': {
    'dartc_ir/lir.dart',
    'dartc_ir/mir.dart',
    'dartc_ir/ssa.dart',
    'dartc_ir/word_builder.dart',
  },
  'dartc_sources': {'analyzer/', 'dartc/compiler_api.dart'},
  'dartc_windows': {
    'dartc_aarch64/assembler.dart',
    'dartc_aarch64/dartc_aarch64.dart',
    'dartc_ir/lir.dart',
    'dartc_ir/ssa.dart',
    'dartc_ir/word_builder.dart',
    'dartc_isa/dartc_isa.dart',
    'dartc_linker/dartc_linker.dart',
    'dartc_object/bytes.dart',
    'dartc_object/coff.dart',
    'dartc_object/dartc_object.dart',
    'dartc_x86_64/dartc_x86_64.dart',
  },
  'dartc_x86_64': {
    'dartc_ir/lir.dart',
    'dartc_ir/ssa.dart',
    'dartc_ir/word_builder.dart',
    'dartc_isa/allocation.dart',
    'dartc_isa/dartc_isa.dart',
    'dartc_isa/moves.dart',
    'dartc_object/dartc_object.dart',
  },
};

/// What the tests of every package can use. The error of a failed check is an
/// object of a `dart:` library, so even one body needs the libraries.
const _testImports = {'test/test.dart', 'dartc_sources/dartc_sources.dart'};

const _irImports = <String, Set<String>>{
  'ssa.dart': {},
  'mir.dart': {'ssa.dart'},
  'lir.dart': {'ssa.dart'},
  'verify.dart': {'lir.dart', 'mir.dart', 'ssa.dart'},
  'word_builder.dart': {'lir.dart', 'ssa.dart'},
};

const _driver = 'dartc_driver/dartc_driver.dart';

const _legacyPackage = 'dartc_compiler';
const _legacyDependencies = {'analyzer', 'dartc', 'dartc_driver'};

/// Legacy callers still need these bridges during the migration to pub/.
const _legacyBridges = {
  'src/lib/driver.dart',
  'src/lib/native.dart',
  'src/lib/src/driver/compile.dart',
  'src/lib/src/driver/packaged.dart',
  'src/lib/src/driver/sdk.dart',
  'src/lib/src/emit/code.dart',
  'src/lib/src/lower/system_calls.dart',
  'src/lib/src/source/analysis.dart',
  'src/lib/src/source/archive.dart',
  'src/lib/src/source/sdk.dart',
  'src/lib/src/source/sdk_files.dart',
  'src/lib/src/translate/program.dart',
  'src/lib/src/translate/translate.dart',
};

/// Cross-package re-exports still used by legacy callers. Empty sets mark
/// whole-library exports that predate the check.
const _exports = <String, Map<String, Set<String>>>{
  'pub/dartc_driver/lib/dartc_driver.dart': {
    'dartc_aarch64/assembler.dart': {'Arm64Assembler', 'Condition', 'Neon'},
    'dartc_assets/dartc_assets.dart': {
      'AssetDemands',
      'AssetFailure',
      'CodeSupply',
      'parseAssets',
    },
    'dartc_ffi/dartc_ffi.dart': {},
    'dartc_frontend/dartc_frontend.dart': {'LibraryResolver'},
    'dartc_hooks/dartc_hooks.dart': {'runBuildHooks'},
    'dartc_ir/verify.dart': {'SsaVerificationError'},
    'dartc_isa/dartc_isa.dart': {'Access', 'Assembler', 'CodeLabel'},
    'dartc_object/dartc_object.dart': {'DataFragment', 'NativeObject'},
    'dartc_sources/dartc_sources.dart': {
      'Program',
      'Sources',
      'StandardLibraries',
    },
    'dartc_x86_64/dartc_x86_64.dart': {
      'Alu',
      'Memory',
      'Shift',
      'Sse',
      'X64Assembler',
      'X64Condition',
    },
  },
};

/// What compiler packages use of the published compiler API.
/// The command is made of it, and is not limited to some names.
const _compilerApi = <String, Set<String>>{
  'pub/dartc_driver/lib/dartc_driver.dart': {
    'CompileFailure',
    'SourceProblem',
    'LibraryKind',
    'Target',
  },
  'pub/dartc_driver/lib/src/output.dart': {'LibraryKind', 'Target'},
  'pub/dartc_ffi/lib/src/native_types.dart': {'Target'},
  'pub/dartc_sources/lib/src/session.dart': {'CompileFailure', 'SourceProblem'},
  'pub/dartc_sources/test/sources_test.dart': {'CompileFailure'},
};

/// Diagnostics for declarations in production manifests and Dart libraries.
List<String> dependencyViolations(Iterable<String> paths) {
  final root = Directory.current.uri;
  return [
    ..._manifestViolations(),
    for (final path in paths)
      if (_owner(path) case final owner?)
        ..._directiveViolations(root, path, owner),
  ];
}

Iterable<String> _manifestViolations() sync* {
  final pub = Process.runSync(Platform.resolvedExecutable, [
    'pub',
    'deps',
    '--json',
  ]);
  if (pub.exitCode != 0) {
    yield 'Cannot read workspace dependencies: ${pub.stderr}';
    return;
  }
  final resolution = jsonDecode(pub.stdout as String) as Map<String, Object?>;
  final packages = (resolution['packages'] as List<Object?>)
      .cast<Map<String, Object?>>();
  final graph = <String, Set<String>>{};
  for (final package in packages) {
    if (package['kind'] != 'root') continue;
    final owner = package['name'] as String;
    // The workspace and its tools are not part of the compiler.
    if (const {
      'dartc_workspace',
      'dartc_bench',
      'dartc_fuzz',
    }.contains(owner)) {
      continue;
    }
    final imports = _imports[owner];
    final manifest = switch (owner) {
      _legacyPackage => 'src/pubspec.yaml',
      _ => 'pub/$owner/pubspec.yaml',
    };
    if (imports == null && owner != _legacyPackage) {
      yield '$manifest: $owner has no compiler dependency policy';
      continue;
    }
    final allowed = owner == _legacyPackage
        ? _legacyDependencies
        : {for (final uri in imports!) uri.split('/').first};
    final declared = graph[owner] = {
      for (final name in package['directDependencies'] as List<Object?>)
        name as String,
    };
    for (final dependency in declared) {
      if (!allowed.contains(dependency)) {
        yield '$manifest: $owner cannot declare $dependency';
      }
    }
  }
  final remaining = graph.keys.toSet();
  while (remaining.isNotEmpty) {
    final leaves = remaining
        .where((owner) => !graph[owner]!.any(remaining.contains))
        .toList();
    if (leaves.isEmpty) {
      yield 'Workspace dependency cycle among ${remaining.join(', ')}';
      break;
    }
    remaining.removeAll(leaves);
  }
}

Iterable<String> _directiveViolations(
  Uri root,
  String path,
  String owner,
) sync* {
  final unit = parseString(
    content: File(path).readAsStringSync(),
    path: path,
    throwIfDiagnostics: false,
  ).unit;
  for (final directive in unit.directives) {
    final references = [
      if (directive is UriBasedDirective) directive.uri,
      if (directive is PartOfDirective) ?directive.uri,
      if (directive is NamespaceDirective)
        for (final configuration in directive.configurations) configuration.uri,
    ];
    for (final literal in references) {
      final text = literal.stringValue;
      if (text == null) continue;
      final reason = _boundary(root, path, owner, Uri.parse(text), directive);
      if (reason == null) continue;
      final at = unit.lineInfo.getLocation(literal.offset);
      yield '$path:${at.lineNumber}:${at.columnNumber}: $owner → $text: $reason';
    }
  }
}

String? _owner(String path) => switch (path.split('/')) {
  ['pub', final package, ...] => package,
  ['src', 'lib', ...] => _legacyPackage,
  _ => null,
};

String? _boundary(
  Uri root,
  String path,
  String owner,
  Uri uri,
  Directive directive,
) {
  if (uri.scheme == 'dart') {
    return owner != _legacyPackage && uri.path.startsWith('_')
        ? 'use the public SDK, never a private SDK bridge'
        : null;
  }
  if (uri.scheme != 'package') {
    final location = root.resolve(path).resolveUri(uri).toString();
    final prefix = root.toString();
    if (!uri.hasScheme && location.startsWith(prefix)) {
      final target = location.substring(prefix.length);
      if (_owner(target) == owner) return _withinPackage(owner, path, target);
    }
    return 'relative references must stay within their package';
  }
  final destination = uri.pathSegments.first;
  final reference = uri.pathSegments.join('/');
  if (owner == destination) {
    return _withinPackage(
      owner,
      path,
      'pub/$owner/lib/${uri.pathSegments.skip(1).join('/')}',
    );
  }
  if (directive is! NamespaceDirective) {
    return 'parts must stay within their package';
  }
  if (owner == _legacyPackage) {
    return !_legacyDependencies.contains(destination) ||
            destination == 'dartc_driver' &&
                !(reference == _driver && _legacyBridges.contains(path))
        ? 'use the existing legacy driver bridges'
        : null;
  }
  if (directive is ExportDirective) {
    final names = _exports[path]?[reference];
    return names != null && _showsOnly(directive, names)
        ? null
        : 'outside the existing cross-package re-exports';
  }
  if (path.startsWith('pub/$owner/test/') &&
      directive is ImportDirective &&
      _testImports.contains(reference)) {
    return null;
  }
  if (reference == 'dartc/compiler_api.dart' &&
      owner != 'dartc_command' &&
      !_showsOnly(directive, _compilerApi[path] ?? const {'-'})) {
    return 'outside the names this file may use of the published compiler API';
  }
  final allowed = _imports[owner] ?? const <String>{};
  return allowed.any(
        (entry) => entry.endsWith('/')
            ? reference.startsWith(entry)
            : reference == entry,
      )
      ? null
      : 'outside the public dependency paths of this package';
}

String? _withinPackage(String owner, String path, String target) {
  final prefix = 'pub/$owner/lib/';
  if (!path.startsWith(prefix)) return null;
  if (!target.startsWith(prefix)) return 'library references must stay in lib/';
  // The files in src/ are parts of one of the libraries.
  if (owner != 'dartc_ir' || target.startsWith('${prefix}src/')) return null;
  final imports = _irImports[path.substring(prefix.length)];
  return imports == null || imports.contains(target.substring(prefix.length))
      ? null
      : 'outside the allowed IR phase dependencies';
}

bool _showsOnly(NamespaceDirective directive, Set<String> names) =>
    names.isEmpty ||
    switch (directive.combinators.singleOrNull) {
      ShowCombinator(:final shownNames) => shownNames.every(
        (name) => names.contains(name.name),
      ),
      _ => false,
    };
