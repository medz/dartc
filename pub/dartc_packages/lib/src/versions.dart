/// Versions of packages, and sets of them.
/// [Semantic versioning](https://semver.org/spec/v2.0.0-rc.1.html), whose first
/// release candidate orders what follows a plus sign, too, as pub does.
library;

final class Version._(
  final int major,
  final int minor,
  final int patch,

  /// What follows a hyphen, and a plus sign: numbers and texts.
  final List<Object> _early,
  final List<Object> _build,
  final String _text,
) implements Comparable<Version> {
  new(int major, int minor, int patch)
    : this._(major, minor, patch, const [], const [], '$major.$minor.$patch');

  /// The version before all others with the numbers of this one.
  Version get first =>
      ._(major, minor, patch, const [0], const [], '$_numbers-0');

  static final _form = RegExp(
    r'(\d+)\.(\d+)\.(\d+)'
    r'(?:-([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?'
    r'(?:\+([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?',
  );

  /// The version at the start of [text] behind [at], if there is one.
  static Version? _at(String text, int at) {
    final match = _form.matchAsPrefix(text, at);
    if (match == null) return null;
    List<Object> parts(String? all) => [
      for (final part in all?.split('.') ?? const <String>[])
        // A hyphen belongs to a text and is no sign.
        part.startsWith('-') ? part : int.tryParse(part, radix: 10) ?? part,
    ];
    return ._(
      int.parse(match[1]!),
      int.parse(match[2]!),
      int.parse(match[3]!),
      parts(match[4]),
      parts(match[5]),
      match[0]!,
    );
  }

  static Version parse(String text) {
    final version = _at(text, 0);
    if (version == null || version._text.length != text.length) {
      throw FormatException('Expected a version such as 1.2.3', text);
    }
    return version;
  }

  String get _numbers => '$major.$minor.$patch';
  bool get isEarly => _early.isNotEmpty;

  /// The next version that may break what works with this one.
  Version get _breaking =>
      major == 0 ? Version(0, minor + 1, 0) : Version(major + 1, 0, 0);

  bool _hasNumbersOf(Version other) =>
      major == other.major && minor == other.minor && patch == other.patch;

  @override
  int compareTo(Version other) {
    if (major != other.major) return major - other.major;
    if (minor != other.minor) return minor - other.minor;
    if (patch != other.patch) return patch - other.patch;
    if (isEarly != other.isEarly) return isEarly ? -1 : 1;
    final early = _compare(_early, other._early);
    return early != 0 ? early : _compare(_build, other._build);
  }

  static int _compare(List<Object> a, List<Object> b) {
    for (var i = 0; i < a.length && i < b.length; i++) {
      final order = switch ((a[i], b[i])) {
        (final int one, final int other) => one.compareTo(other),
        (int _, _) => -1,
        (_, int _) => 1,
        (final one, final other) => '$one'.compareTo('$other'),
      };
      if (order != 0) return order;
    }
    return a.length - b.length;
  }

  @override
  bool operator ==(Object other) => other is Version && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(major, minor, patch, _early.length);

  @override
  String toString() => _text;
}

/// A place between two versions: just before [version] or just behind it.
final class _Cut(final Version version, {required final bool isBehind}) {
  int compareTo(_Cut other) {
    final order = version.compareTo(other.version);
    return order != 0 || isBehind == other.isBehind
        ? order
        : (isBehind ? 1 : -1);
  }
}

/// A set of versions: those between every other pair of cuts.
final class const Versions._(
  /// Whether the versions before all cuts are in it.
  final bool _hasLowest,
  final List<_Cut> _cuts,
) {
  static const none = Versions._(false, []), any = Versions._(true, []);

  /// Only [version].
  factory only(Version version) => ._(false, [
    _Cut(version, isBehind: false),
    _Cut(version, isBehind: true),
  ]);

  /// Those from [low] on that are before [high]. Null leaves an end open.
  factory between(Version? low, Version? high) => ._(low == null, [
    if (low != null) _Cut(low, isBehind: false),
    if (high != null) _Cut(high, isBehind: false),
  ]);

  static final _comparison = RegExp(r'\s*([<>]=?|\^)?\s*');

  /// The versions that [text] allows, such as `^1.2.0` or `>=1.2.0 <3.0.0`.
  /// [Constraints](https://dart.dev/tools/pub/dependencies#version-constraints)
  factory parse(String text) {
    if (text.trim() case '' || 'any') return any;
    _Cut? low, high;
    var at = 0;
    void raise(_Cut cut) {
      if (low == null || cut.compareTo(low!) > 0) low = cut;
    }

    void lower(_Cut cut) {
      if (high == null || cut.compareTo(high!) < 0) high = cut;
    }

    final end = text.trimRight().length;
    while (at < end) {
      final comparison = _comparison.matchAsPrefix(text, at)!;
      final version = Version._at(text, comparison.end);
      if (version == null) {
        throw FormatException('Expected versions such as ^1.2.3', text);
      }
      at = comparison.end + version._text.length;
      final before = _Cut(version, isBehind: false);
      final behind = _Cut(version, isBehind: true);
      switch (comparison[1]) {
        case '<':
          lower(before);
        case '<=':
          lower(behind);
        case '>':
          raise(behind);
        case '>=':
          raise(before);
        case '^':
          raise(before);
          lower(_Cut(version._breaking.first, isBehind: false));
        default:
          raise(before);
          lower(behind);
      }
    }
    // Nobody who wants less than 2.0.0 wants what comes to be 2.0.0.
    if (high case final cut? when !cut.isBehind && !cut.version.isEarly) {
      final low_ = low?.version;
      if (low_ == null || !low_.isEarly || !low_._hasNumbersOf(cut.version)) {
        high = _Cut(cut.version.first, isBehind: false);
      }
    }
    if (low != null && high != null && low!.compareTo(high!) >= 0) return none;
    return ._(low == null, [?low, ?high]);
  }

  bool get isEmpty => !_hasLowest && _cuts.isEmpty;
  bool get isAny => _hasLowest && _cuts.isEmpty;

  /// The version from which on this has some, or null if it has the lowest.
  Version? get lowest => _hasLowest ? null : _cuts.firstOrNull?.version;

  /// The version before which this ends, or null if it has no such end.
  Version? get end => _hasLowest == _cuts.length.isEven || _cuts.last.isBehind
      ? null
      : _cuts.last.version;

  bool contains(Version version) {
    var isIn = _hasLowest;
    for (final cut in _cuts) {
      final order = cut.version.compareTo(version);
      if (order > 0 || order == 0 && cut.isBehind) break;
      isIn = !isIn;
    }
    return isIn;
  }

  Versions get others => ._(!_hasLowest, _cuts);

  Versions operator &(Versions other) => _join(other, both: true);
  Versions operator |(Versions other) => _join(other, both: false);

  Versions _join(Versions other, {required bool both}) {
    bool join(bool a, bool b) => both ? a && b : a || b;
    var i = 0, j = 0, a = _hasLowest, b = other._hasLowest;
    final cuts = <_Cut>[];
    var isIn = join(a, b);
    final hasLowest = isIn;
    while (i < _cuts.length || j < other._cuts.length) {
      final order = i == _cuts.length
          ? 1
          : j == other._cuts.length
          ? -1
          : _cuts[i].compareTo(other._cuts[j]);
      final cut = order <= 0 ? _cuts[i] : other._cuts[j];
      if (order <= 0) {
        i++;
        a = !a;
      }
      if (order >= 0) {
        j++;
        b = !b;
      }
      if (join(a, b) == isIn) continue;
      isIn = !isIn;
      cuts.add(cut);
    }
    return ._(hasLowest, cuts);
  }

  /// This as lock files write it.
  @override
  String toString() => _write(short: false);

  /// This for people, who write `^1.2.0` if that says the same.
  String get told => _write(short: true);

  String _write({required bool short}) {
    if (isEmpty) return 'none';
    if (isAny) return 'any';
    final parts = <String>[];
    for (var i = _hasLowest ? -1 : 0; i < _cuts.length; i += 2) {
      final low = i < 0 ? null : _cuts[i];
      final high = i + 1 < _cuts.length ? _cuts[i + 1] : null;
      if (low != null && high != null && low.version == high.version) {
        parts.add('${low.version}');
        continue;
      }
      if (short &&
          low != null &&
          high != null &&
          !low.isBehind &&
          !high.isBehind &&
          high.version == low.version._breaking.first) {
        parts.add('^${low.version}');
        continue;
      }
      parts.add(
        [
          if (low != null) '${low.isBehind ? '>' : '>='}${low.version}',
          if (high != null) '${high.isBehind ? '<=' : '<'}${_shown(high)}',
        ].join(' '),
      );
    }
    return parts.join(' or ');
  }

  static String _shown(_Cut high) {
    final version = high.version;
    return !high.isBehind && '$version' == '${version._numbers}-0'
        ? version._numbers
        : '$version';
  }
}
