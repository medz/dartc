import 'dart:io';

import 'change.dart';
import 'configuration.dart';
import 'git.dart';
import 'lock.dart';
import 'outcome.dart';
import 'pubspec.dart';
import 'server.dart';
import 'solver.dart';
import 'versions.dart';
import 'workspace.dart';

/// Finds versions of all packages that the package or workspace around
/// the absolute path [directory] needs, gets them, and tells in `.dart_tool` where they are, and
/// in `pubspec.lock` which they are. What that names stays as long as it fits,
/// apart from what [change] tells.
///
/// [language] is the version of the language that the packages can use. With
/// [keepsLock], another version than the lock file names is a failure, and with
/// [needsLock] a missing one too. The packages are kept in [cache], by default
/// that of the user.
///
/// Throws a [PackageFailure] or a [SolveFailure].
Future<Outcome> getPackages(
  String directory, {
  required String language,
  Change change = const Change(),
  bool keepsLock = false,
  bool needsLock = false,
  String? cache,
}) async {
  final servers = Servers(cache ?? _cacheOf(Platform.environment));
  try {
    final own =
        Workspace.packageAround(directory) ??
        (throw PackageFailure(
          'There is no pubspec.yaml here or above. To start a project, run '
          '"dartc create".',
        ));
    final additions = await change.additions(own, directory, servers.cache);
    final text = File('$own/pubspec.yaml').readAsStringSync();
    final asked = change.asked(text, additions);
    final workspace = Workspace.around(own, asked);
    final root = workspace.root, lock = readLock(root);
    // What stays as it is, if that fits.
    final added = {for (final addition in additions) addition.name};
    final kept = {...lock}
      ..removeWhere((name, _) => change.updates(name) || added.contains(name));
    final catalog = _Catalog(workspace, kept, servers, language, change);
    final found = await catalog.solve();
    await catalog.fetch(found);
    final locked = catalog.lockOf(found)
      ..sort((a, b) => a.package.name.compareTo(b.package.name));
    final file = File('$root/pubspec.lock'), isFirst = !file.existsSync();
    final named = <String>[], others = <String>[];
    if (needsLock && isFirst) named.add('There is no such file.');
    _compare(
      lock,
      locked,
      added,
      change.namedIn(text),
      (name) => workspace.named.contains(name) || change.removed.contains(name),
      named,
      others,
    );
    final newer = change.updated == null
        ? const <String>[]
        : await catalog.newerThan(found);
    final outcome = Outcome(
      named: named,
      others: others,
      count: locked.length,
      isFirst: isFirst,
      newer: newer,
    );
    final mustFit = needsLock || keepsLock && !isFirst;
    if (mustFit && named.length + others.length > 0) {
      throw PackageFailure(
        'pubspec.lock does not fit pubspec.yaml:\n'
        '  ${outcome.lines.join('\n  ')}\n'
        'Run "dartc install" and commit pubspec.lock.',
      );
    }
    change.write(workspace, own, asked, additions, {
      for (final it in locked) it.package.name: it.version,
    });
    if (!mustFit) {
      final text = textOfLock(locked, _sdkOf(found.values));
      replace(file, text);
    }
    writeConfiguration(workspace, [
      for (final MapEntry(key: package, value: release) in found.entries)
        if (package.source is! Own)
          Placed(package.source, release.pubspec, release.directory!),
    ], servers.cache);
    return outcome;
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

/// Adds a line to [named] or [others] for each package that is not as before,
/// or is among [added], some of which are there [already]. [isNamed] tells
/// which.
void _compare(
  Map<String, Locked> before,
  List<Locked> after,
  Set<String> added,
  Map<Object?, Object?> already,
  bool Function(String name) isNamed,
  List<String> named,
  List<String> others,
) {
  final gone = {...before};
  for (final now in after) {
    final Locked(package: Package(:name), :version) = now;
    final old = gone.remove(name);
    final String line;
    if (old != null && old.version != version) {
      line = '$name ${old.version} -> $version';
    } else if (old == null || added.contains(name)) {
      line = already.containsKey(name) && old != null
          ? '$name $version is there already'
          : '+ $name $version';
    } else if ('${old.package.source}' != '${now.package.source}' ||
        old.commit != now.commit ||
        old.digest != now.digest) {
      line = '$name $version, with other contents';
    } else {
      continue;
    }
    (isNamed(name) ? named : others).add(line);
  }
  for (final name in gone.keys) {
    (isNamed(name) ? named : others).add('- $name');
  }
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
      'needs Dart $sdk, and dartc has ${_catalog.language}',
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
  final String language,
  final Change _change,
) implements Catalog<Package> {
  late final _repositories = Repositories(_servers.cache, _workspace.root);

  /// The versions of the SDK with the same language: none of them has less.
  late final Versions sdk = _versionsWith(language);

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
            target.source is Hosted &&
            _change.goesBeyond &&
            _change.updates(name)) {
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
            Pubspec(release.pubspec, package.source),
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

  /// The versions that are out of packages that were updated and the user named,
  /// beyond those that were [found].
  Future<List<String>> newerThan(Map<Package, _Release> found) async {
    final newer = <String>[];
    if (_isLocked) return newer;
    for (final MapEntry(key: package, value: release) in found.entries) {
      final Package(:name, :source) = package;
      final counts =
          source is Hosted &&
          _change.updates(name) &&
          _workspace.named.contains(name) &&
          !_overrides.containsKey(name);
      if (!counts) continue;
      final version = release.version;
      for (final other in (await _all(name, package, source.url)).reversed) {
        final latest = other.version;
        if (latest.compareTo(version) <= 0) break;
        if (latest.isEarly || other.problem != null) continue;
        newer.add('$name $latest is out, $version stays.');
        break;
      }
    }
    return newer;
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
