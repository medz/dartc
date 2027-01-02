import 'dart:convert';
import 'dart:io';

import 'syntax.dart';

/// Public libraries each compiler package can use. A trailing slash names a
/// namespace of public libraries. Keep this in step with ARCHITECTURE.md.
const _imports = <String, Set<String>>{
  'dartc': {},
  'dartc_aarch64': {
    'dartc_ir/lir.dart',
    'dartc_ir/ssa.dart',
    'dartc_isa/allocation.dart',
    'dartc_isa/dartc_isa.dart',
    'dartc_isa/moves.dart',
    'dartc_object/dartc_object.dart',
  },
  'dartc_analysis': {'dartc_syntax/dartc_syntax.dart'},
  'dartc_assets': {},
  'dartc_command': {
    'dartc/compiler.dart',
    'dartc_digest/dartc_digest.dart',
    'dartc_driver/dartc_driver.dart',
    'dartc_packages/dartc_packages.dart',
    'dartc_packages/yaml.dart',
    'dartc_sources/dartc_sources.dart',
    // What a file says at its top: how its tests run, or that it is a part.
    'dartc_syntax/dartc_syntax.dart',
  },
  'dartc_digest': {},
  'dartc_driver': {
    'dartc/compiler.dart',
    'dartc_aarch64/dartc_aarch64.dart',
    'dartc_assets/dartc_assets.dart',
    'dartc_digest/dartc_digest.dart',
    'dartc_ffi/dartc_ffi.dart',
    'dartc_frontend/dartc_frontend.dart',
    'dartc_hooks/dartc_hooks.dart',
    'dartc_ir/lir.dart',
    'dartc_ir/mir.dart',
    'dartc_ir/program.dart',
    'dartc_ir/ssa.dart',
    'dartc_ir/verify.dart',
    'dartc_ir/word_builder.dart',
    'dartc_isa/allocation.dart',
    'dartc_isa/dartc_isa.dart',
    'dartc_linker/dartc_linker.dart',
    'dartc_linux/dartc_linux.dart',
    'dartc_linux/services.dart',
    'dartc_lowering/dartc_lowering.dart',
    'dartc_macos/dartc_macos.dart',
    'dartc_object/dartc_object.dart',
    'dartc_object/dwarf.dart',
    'dartc_object/elf.dart',
    'dartc_optimize/dartc_optimize.dart',
    'dartc_runtime/console.dart',
    'dartc_runtime/dartc_runtime.dart',
    'dartc_runtime/search_path.dart',
    'dartc_sources/dartc_sources.dart',
    'dartc_windows/dartc_windows.dart',
    'dartc_windows/services.dart',
    'dartc_x86_64/dartc_x86_64.dart',
  },
  'dartc_ffi': {'dartc/compiler.dart'},
  'dartc_frontend': {
    'dartc/compiler.dart',
    'dartc_analysis/dartc_analysis.dart',
    'dartc_ffi/dartc_ffi.dart',
    'dartc_ir/mir.dart',
    'dartc_ir/program.dart',
    'dartc_ir/ssa.dart',
    'dartc_ir/tags.dart',
    'dartc_syntax/dartc_syntax.dart',
  },
  'dartc_hooks': {
    'dartc_assets/dartc_assets.dart',
    'dartc_digest/dartc_digest.dart',
    'dartc_packages/dartc_packages.dart',
    'dartc_packages/yaml.dart',
  },
  'dartc_ir': {},
  'dartc_isa': {
    'dartc_ir/lir.dart',
    'dartc_ir/ssa.dart',
    'dartc_object/dartc_object.dart',
  },
  'dartc_libraries': {'tls/files.dart', 'tls/system.dart', 'tls/tls.dart'},
  'dartc_linker': {'dartc_object/dartc_object.dart'},
  'dartc_linux': {
    'dartc_aarch64/assembler.dart',
    'dartc_aarch64/dartc_aarch64.dart',
    'dartc_ir/lir.dart',
    'dartc_ir/ssa.dart',
    'dartc_ir/word_builder.dart',
    'dartc_isa/dartc_isa.dart',
    'dartc_linker/dartc_linker.dart',
    'dartc_object/bytes.dart',
    'dartc_object/dartc_object.dart',
    'dartc_object/elf.dart',
    'dartc_runtime/dartc_runtime.dart',
    'dartc_x86_64/dartc_x86_64.dart',
  },
  'dartc_lowering': {
    'dartc_ir/lir.dart',
    'dartc_ir/mir.dart',
    'dartc_ir/ssa.dart',
    'dartc_runtime/dartc_runtime.dart',
  },
  'dartc_macos': {
    'dartc_aarch64/dartc_aarch64.dart',
    'dartc_digest/dartc_digest.dart',
    'dartc_linker/dartc_linker.dart',
    'dartc_object/bytes.dart',
    'dartc_object/dartc_object.dart',
    'dartc_object/macho.dart',
    'dartc_object/macho_archive.dart',
    'dartc_object/macho_symbols.dart',
    'dartc_x86_64/dartc_x86_64.dart',
  },
  'dartc_object': {'dartc_digest/dartc_digest.dart'},
  'dartc_optimize': {'dartc_ir/mir.dart', 'dartc_ir/ssa.dart'},
  'dartc_packages': {
    'dartc_digest/dartc_digest.dart',
    'tls/system.dart',
    'tls/tls.dart',
  },
  'dartc_runtime': {
    'dartc_ir/lir.dart',
    'dartc_ir/mir.dart',
    'dartc_ir/ssa.dart',
    'dartc_ir/tags.dart',
    'dartc_ir/verify.dart',
    'dartc_ir/word_builder.dart',
    // What the functions in Dart ask of the machine.
    'dartc_libraries/primitives.dart',
  },
  'dartc_sources': {
    'dartc/compiler.dart',
    'dartc_analysis/dartc_analysis.dart',
    'dartc_digest/dartc_digest.dart',
    'dartc_syntax/dartc_syntax.dart',
  },
  'dartc_syntax': {},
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
    'dartc_runtime/dartc_runtime.dart',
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
  'tls': {},
};

/// The `dart:` libraries that a package may use, if not all of them. TLS takes
/// and gives bytes, and leaves it to others to carry them.
const _sdkImports = <String, Set<String>>{
  'tls': {'convert', 'math', 'typed_data'},
};

/// The libraries of such a package that may use all of them.
const _systemLibraries = {
  'pub/tls/lib/src/apple_trust.dart',
  'pub/tls/lib/src/server_socket.dart',
  'pub/tls/lib/src/socket.dart',
  'pub/tls/lib/src/system_roots.dart',
  'pub/tls/lib/src/system_trust.dart',
  'pub/tls/lib/src/windows_trust.dart',
};

/// What the tests of every package can use. The error of a failed check is an
/// object of a `dart:` library, so even one body needs the libraries.
const _testImports = {
  'dartc/compiler.dart',
  'dartc_analysis/dartc_analysis.dart',
  'dartc_command/dartc_command.dart',
  'dartc_sources/dartc_sources.dart',
  'dartc_syntax/dartc_syntax.dart',
  'test/test.dart',
};

const _irImports = <String, Set<String>>{
  'ssa.dart': {},
  'mir.dart': {'ssa.dart'},
  'lir.dart': {'ssa.dart'},
  'program.dart': {'mir.dart', 'ssa.dart'},
  'verify.dart': {'lir.dart', 'mir.dart', 'ssa.dart'},
  'word_builder.dart': {'lir.dart', 'ssa.dart'},
};

/// The only re-exports from one package of the compiler by another.
const _exports = <String, Map<String, Set<String>>>{
  'pub/dartc_driver/lib/dartc_driver.dart': {
    'dartc_assets/dartc_assets.dart': {
      'AssetDemands',
      'AssetFailure',
      'CodeSupply',
      'LibraryFile',
      'SystemUse',
      'parseAssets',
    },
    'dartc_hooks/dartc_hooks.dart': {'HookAssets', 'runBuildHooks'},
    'dartc_ir/program.dart': {'Refusal'},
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
  'pub/dartc_ffi/lib/src/convention.dart': {'Target'},
  'pub/dartc_ffi/lib/src/kernel.dart': {'Target'},
  'pub/dartc_sources/lib/src/program.dart': {'CompileFailure', 'SourceProblem'},
  'pub/dartc_frontend/lib/src/native_types.dart': {'Target'},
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
    final manifest = 'pub/$owner/pubspec.yaml';
    if (imports == null) {
      yield '$manifest: $owner has no compiler dependency policy';
      continue;
    }
    final allowed = {for (final uri in imports) uri.split('/').first};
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
  final source = Syntax(path, skipsBodies: true), tree = source.tree;
  for (final directive in source.directives) {
    final kind = tree.kind(directive);
    if (kind == .library) continue;
    final references = [
      tree.leftNode(directive),
      if (kind == .import || kind == .export)
        for (final configuration in source.all(
          ImportParts(tree.rightPlace(directive)).configurations(tree),
        ))
          tree.nodeAt(tree.rightPlace(configuration), 1),
    ];
    for (final literal in references) {
      final text = stringOf(tree, literal);
      if (text == null) continue;
      final reason = _boundary(root, source, owner, Uri.parse(text), directive);
      if (reason == null) continue;
      final at = source.positionOf(tree.start(literal));
      yield '$path:${at.line}:${at.column}: $owner → $text: $reason';
    }
  }
}

String? _owner(String path) => switch (path.split('/')) {
  ['pub', final package, ...] => package,
  _ => null,
};

String? _boundary(
  Uri root,
  Syntax source,
  String owner,
  Uri uri,
  Node directive,
) {
  final path = source.path, kind = source.tree.kind(directive);
  if (uri.scheme == 'dart' || uri.scheme == 'dartc') {
    if (uri.path.startsWith('_')) {
      return 'use the public SDK, never a private SDK bridge';
    }
    final libraries = _sdkImports[owner];
    return libraries == null ||
            libraries.contains(uri.path) ||
            _systemLibraries.contains(path) ||
            !path.startsWith('pub/$owner/lib/')
        ? null
        : 'outside the libraries of the SDK that this package may use';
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
  if (kind != .import && kind != .export) {
    return 'parts must stay within their package';
  }
  if (kind == .export) {
    final names = _exports[path]?[reference];
    return names != null && _showsOnly(source, directive, names)
        ? null
        : 'outside the cross-package re-exports';
  }
  if (path.startsWith('pub/$owner/test/') &&
      kind == .import &&
      _testImports.contains(reference)) {
    return null;
  }
  if (reference == 'dartc/compiler.dart' &&
      owner != 'dartc_command' &&
      !_showsOnly(source, directive, _compilerApi[path] ?? const {'-'})) {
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

bool _showsOnly(Syntax source, Node directive, Set<String> allowed) {
  final tree = source.tree;
  final combinators = source.all(
    ImportParts(tree.rightPlace(directive)).combinators(tree),
  );
  if (combinators.length != 1 || tree.kind(combinators.single) != .show) {
    return false;
  }
  final shown = tree.leftPlace(combinators.single);
  return Iterable.generate(
    tree.count(shown),
    (i) => names.text(NameId(tree.item(shown, i))),
  ).every(allowed.contains);
}
