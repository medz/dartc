import 'dart:io';

import 'change.dart';
import 'configuration.dart';
import 'git.dart';
import 'lock.dart';
import 'pubspec.dart';
import 'server.dart';
import 'solver.dart';
import 'versions.dart';
import 'workspace.dart';

/// Finds versions of all packages that the package or workspace around
/// [directory] needs, gets them, and tells in `.dart_tool` where they are, and
/// in `pubspec.lock` which they are. What that names stays as long as it fits,
/// apart from what [change] tells.
///
/// [language] is the version of the language that the packages can use. With
/// [keepsLock], another version than the lock file names is a failure. Tells
/// [output] what changed. The packages are kept in [cache], by default that of
/// the user.
///
/// Throws a [PackageFailure] or a [SolveFailure].
Future<void> getPackages(
  String directory, {
  required String language,
  required StringSink output,
  Change change = const Change(),
  bool keepsLock = false,
  String? cache,
}) async {
  final servers = Servers(cache ?? _cacheOf(Platform.environment));
  try {
    final own = Workspace.packageAround(directory);
    final asked = change.asked(File('$own/pubspec.yaml').readAsStringSync());
    final workspace = Workspace.around(own, asked);
    final root = workspace.root, lock = readLock(root);
    // What stays as it is, if that fits.
    final kept = {...lock}..removeWhere((name, _) => change.upgrades(name));
    final catalog = _Catalog(workspace, kept, servers, language, change);
    final found = await catalog.solve();
    await catalog.fetch(found);
    final locked = catalog.lockOf(found)
      ..sort((a, b) => a.package.name.compareTo(b.package.name));
    final changes = _changes(lock, locked);
    if (keepsLock && changes.isNotEmpty) {
      throw PackageFailure(
        'pubspec.lock does not fit the pubspec.yaml:\n${changes.join('\n')}',
      );
    }
    change.write(workspace, own, asked, {
      for (final it in locked) it.package.name: it.version,
    }, output);
    final text = textOfLock(locked, _sdkOf(found.values));
    if (!keepsLock) replace(File('$root/pubspec.lock'), text);
    writeConfiguration(workspace, [
      for (final MapEntry(key: package, value: release) in found.entries)
        if (package.source is! Own)
          Placed(package.source, release.pubspec, release.directory!),
    ], servers.cache);
    changes.forEach(output.writeln);
    output.writeln(
      locked.length == 1
          ? '1 package is ready.'
          : '${locked.length} packages are ready.',
    );
  } finally {
    servers.close();
  }
}

/// Where `pub` keeps the packages of a user.
String _cacheOf(Map<String, String> environment) =>
    switch ((environment['PUB_CACHE'], Platform.isWindows)) {
      (final String directory, _) when directory != '' => Directory(
        directory,
      ).absolute.path,
      (_, true) => '${environment['LOCALAPPDATA']}/Pub/Cache',
      _ => '${environment['HOME']}/.pub-cache',
    };

/// The versions of the SDK that all [releases] allow.
Versions _sdkOf(Iterable<_Release> releases) {
  var sdk = Versions.any;
  for (final release in releases) {
    if (release.pubspec.sdk case final own?) sdk &= own;
  }
  return sdk;
}

/// A line for each package that another version has than before.
List<String> _changes(Map<String, Locked> before, List<Locked> after) {
  final gone = {...before};
  return [
    for (final now in after)
      if (gone.remove(now.package.name) case final old)
        if (old == null)
          '+ ${now.package.name} ${now.version}'
        else if (old.version != now.version ||
            '${old.package.source}' != '${now.package.source}' ||
            old.commit != now.commit ||
            old.digest != now.digest)
          '> ${now.package.name} ${now.version} '
              '(${old.version == now.version ? 'from elsewhere' : 'was ${old.version}'})',
    for (final name in gone.keys) '- $name',
  ];
}

/// A version of a package as a server or a directory has it.
final class _Release(
  final _Catalog _catalog,
  final Package package,
  final Pubspec pubspec,
  @override final Version version, {
  final String? url,
  String? digest,
  final String? commit,

  /// Where it is, once it is there.
  String? directory,
}) implements Candidate {
  String? digest = digest, directory = directory;

  @override
  late final String? problem = switch (pubspec) {
    Pubspec(:final problem?) => problem,
    Pubspec(:final sdk?) when (sdk & _catalog.sdk).isEmpty =>
      'needs a Dart SDK $sdk',
    Pubspec(hasNullSafety: false) => 'is from before null safety',
    _ => null,
  };

  @override
  late final Map<Object, Versions> needs = _catalog.needsOf(package, pubspec);
}

/// Thrown where a lock file does not name a package that is needed.
final class const _Unlocked() implements Exception;

final class _Catalog(
  final Workspace _workspace,
  final Map<String, Locked> _lock,
  final Servers _servers,
  String language,
  final Change _change,
) implements Catalog<Package> {
  late final _repositories = Repositories(_servers.cache, _workspace.root);

  /// The versions of the SDK with the same language: none of them has less.
  final Versions sdk = _versionsWith(language);

  /// The package of the user with a name.
  late final _members = {
    for (final member in _workspace.members)
      member.pubspec.name: Package(member.pubspec.name, Own(member.path)),
  };

  /// What all take in place of a package.
  late final _overrides = _workspace.overrides;

  final _locals = <String, Package>{};

  /// The package that stands for [package]: one of the user, or for a directory
  /// the first that named it, as its path can be relative or not.
  Package _oneOf(Package package) =>
      _members[package.name] ??
      switch (package.source) {
        Local(:final path) =>
          _locals['${package.name} ${joined(_workspace.root, path)}'] ??=
              package,
        _ => package,
      };

  /// Whether only the versions count that the lock file names.
  var _isLocked = true;

  /// Whether repositories stay at the commits that the lock file names.
  var _keepsCommits = true;

  static Versions _versionsWith(String language) {
    final [major, minor] = language.split('.').map(int.parse).toList();
    return .between(
      Version(major, minor, 0),
      Version(major, minor + 1, 0).first,
    );
  }

  /// Takes what the lock file names, or else looks for all versions.
  Future<Map<Package, _Release>> solve() async {
    if (_lock.isNotEmpty) {
      try {
        return await _solve();
      } on SolveFailure {
        // Another version may fit.
      } on _Unlocked {
        // A new one is needed.
      }
    }
    _isLocked = false;
    if (_lock.values.any((locked) => locked.commit != null)) {
      try {
        return await _solve();
      } on SolveFailure {
        // A newer commit may fit.
      }
    }
    _keepsCommits = false;
    return _solve();
  }

  Future<Map<Package, _Release>> _solve() async => {
    for (final MapEntry(:key, :value) in (await solveFor(
      _members.values.first,
      this,
    )).entries)
      key: value as _Release,
  };

  Map<Object, Versions> needsOf(Package package, Pubspec pubspec) {
    final needs = <Object, Versions>{};
    void add(Need need) {
      final Need(package: Package(:name), :versions) = need;
      final Package target;
      var wanted = versions;
      if (_overrides[name] case final other?) {
        target = _oneOf(other.package);
        wanted = .any;
      } else {
        target = _oneOf(need.package);
        if (package.source is Own &&
            need.package.source is Hosted &&
            _change.goesBeyond &&
            _change.upgrades(name)) {
          wanted = .between(versions.lowest, null);
        }
      }
      final known = needs[target];
      needs[target] = known == null ? wanted : known & wanted;
    }

    pubspec.needs.forEach(add);
    pubspec.devNeeds.forEach(add);
    if (package == _members.values.first) {
      for (final member in _members.values.skip(1)) {
        needs[member] ??= .any;
      }
      for (final need in _overrides.values) {
        needs[_oneOf(need.package)] = need.versions;
      }
    }
    // An override can name the package itself.
    return needs..remove(package);
  }

  @override
  bool areRivals(Package one, Package other) => one.name == other.name;

  @override
  Version? favoriteOf(Package package) => _lockOf(package)?.version;

  Locked? _lockOf(Package package) => switch (_lock[package.name]) {
    final locked? when locked.package == package => locked,
    _ => null,
  };

  @override
  Future<List<Candidate>> versionsOf(Package package) async {
    final Package(:name, :source) = package;
    switch (source) {
      case Own(:final path):
        final member = _workspace.members.firstWhere((it) => it.path == path);
        return [_one(package, member.pubspec, '${_workspace.root}/$path')];
      case Local(:final path):
        final place = joined(_workspace.root, path);
        return [_one(package, .at(place, source), place)];
      case Git(:final path):
        final locked = _lockOf(package);
        if (_isLocked && locked == null) throw const _Unlocked();
        final (:commit, :directory) = await _repositories.checkOut(
          source,
          commit: _keepsCommits ? locked?.commit : null,
        );
        final place = joined(directory, path);
        final found = Directory(place);
        if (found.existsSync()) {
          final end = Platform.pathSeparator;
          final whole = Directory(directory).resolveSymbolicLinksSync();
          final real = found.resolveSymbolicLinksSync();
          if (!'$real$end'.startsWith('$whole$end')) {
            throw PackageFailure('$package leads out of its repository.');
          }
        }
        // What it needs from its repository has to be of the same commit.
        final exact = Git(source.url, ref: commit, path: path);
        return [_one(package, .at(place, exact), place, commit: commit)];
      case Hosted(:final url):
        if (!_isLocked) return _all(name, package, url);
        final locked = _lockOf(package);
        if (locked == null) throw const _Unlocked();
        final version = locked.version;
        final digest = await _servers.fetch(
          name,
          '$version',
          url,
          digest: locked.digest,
        );
        final place = _servers.placeOf(name, '$version', url);
        final pubspec = Pubspec.at(place, source);
        return [
          _Release(
            this,
            package,
            pubspec,
            version,
            digest: digest,
            directory: place,
          ),
        ];
    }
  }

  _Release _one(
    Package package,
    Pubspec pubspec,
    String directory, {
    String? commit,
  }) {
    if (pubspec.name != package.name) {
      throw PackageFailure(
        '$directory has the package ${pubspec.name}, not ${package.name}.',
      );
    }
    return _Release(
      this,
      package,
      pubspec,
      pubspec.version,
      commit: commit,
      directory: directory,
    );
  }

  Future<List<_Release>> _all(String name, Package package, String url) async {
    final favorite = favoriteOf(package);
    final all = <_Release>[];
    for (final release in await _servers.releasesOf(name, url)) {
      try {
        final version = Version.parse(release.version);
        if (release.isRetracted && version != favorite) continue;
        all.add(
          _Release(
            this,
            package,
            Pubspec((key) => release.pubspec[key], package.source),
            version,
            url: release.url,
            digest: release.digest,
          ),
        );
      } on FormatException {
        // Servers took other text for versions once.
      }
    }
    return all..sort((a, b) => a.version.compareTo(b.version));
  }

  /// Gets all of [found] that is not here yet.
  Future<void> fetch(Map<Package, _Release> found) => Future.wait([
    for (final MapEntry(key: package, value: release) in found.entries)
      if ((package.source, release.directory) case (Hosted(:final url), null))
        _fetch(package, release, url),
  ], eagerError: true);

  Future<void> _fetch(Package package, _Release release, String url) async {
    final version = release.version, locked = _lockOf(package);
    final kept = locked?.version == version ? locked?.digest : null;
    release
      ..digest = await _servers.fetch(
        package.name,
        '$version',
        url,
        digest: kept ?? release.digest,
        from: release.url,
      )
      ..directory = _servers.placeOf(package.name, '$version', url);
  }

  List<Locked> lockOf(Map<Package, _Release> found) {
    final root = _workspace.members.first.pubspec;
    Set<String> names(Iterable<Need> needs) => {
      for (final need in needs) need.package.name,
    };
    final main = names(root.needs);
    final dev = names(root.devNeeds);
    return [
      for (final MapEntry(key: package, value: release) in found.entries)
        if (package.source is! Own)
          Locked(
            package,
            release.version,
            digest: release.digest,
            commit: release.commit,
            dependency: main.contains(package.name)
                ? 'direct main'
                : dev.contains(package.name)
                ? 'direct dev'
                : _overrides.containsKey(package.name)
                ? 'direct overridden'
                : 'transitive',
          ),
    ];
  }
}
