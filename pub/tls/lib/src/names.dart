/// The names in certificates, the names that programs connect to, and what
/// limits them.
library;

import 'dart:typed_data';

import 'der.dart';

/// A name in an extension, of the kind that [tag] tells.
final class GeneralName(final int tag, final Uint8List value) {
  static const email = 0x81, host = 0x82, directory = 0xa4, address = 0x87;
  static const _uri = 0x86;

  /// The name as text in small letters. Only that of a [host] is used.
  late final text = _small(value);
}

/// The text of [units] with small letters. Only those of ASCII have two forms
/// that are the same in a name.
String _small(Iterable<int> units) => String.fromCharCodes([
  for (final unit in units) unit >= 0x41 && unit <= 0x5a ? unit + 0x20 : unit,
]);

/// Reads the encoded name of an owner or a signer.
Uint8List readName(DerReader reader) {
  final name = reader.element(Tag.sequence);
  final parts = DerReader(name).read(Tag.sequence);
  while (!parts.isEmpty) {
    final attributes = parts.read(Tag.set);
    do {
      final attribute = attributes.read(Tag.sequence);
      attribute
        ..value(Tag.identifier)
        ..element()
        ..close();
    } while (!attributes.isEmpty);
  }
  return name;
}

/// Reads one name or more. An address has [addressScale] times its bytes.
List<GeneralName> readNames(DerReader names, {int addressScale = 1}) {
  final result = <GeneralName>[];
  do {
    result.add(_readGeneralName(names, addressScale));
  } while (!names.isEmpty);
  return result;
}

GeneralName _readGeneralName(DerReader names, int addressScale) {
  final tag = names.tag;
  switch (tag) {
    case GeneralName.directory:
      final inner = names.read(tag), name = readName(inner);
      inner.close();
      return .new(tag, name);
    case GeneralName.email || GeneralName.host || GeneralName._uri:
      final text = names.value(tag);
      for (final unit in text) {
        if (unit > 127) throw malformed;
      }
      return .new(tag, text);
    case GeneralName.address:
      final address = names.value(tag), length = address.length;
      if (length != 4 * addressScale && length != 16 * addressScale) {
        throw malformed;
      }
      return .new(tag, address);
    // Names of other kinds, which nothing here compares.
    case 0xa0 || 0xa3 || 0xa5 || 0x88:
      return .new(tag, names.value(tag));
    default:
      throw malformed;
  }
}

/// Whether [names] have the name or the address [host] of a server.
/// [RFC 9525](https://www.rfc-editor.org/rfc/rfc9525)
///
/// A name of a certificate can start with `*.`, which stands for one label. A
/// name that is not of ASCII has to be given as DNS has it.
bool includesHost(List<GeneralName> names, String host) {
  if (_addressOf(host) case final address?) {
    return names.any(
      (name) => name.tag == GeneralName.address && isSame(name.value, address),
    );
  }
  final wanted = domainOf(host);
  if (wanted == null) return false;
  final dot = wanted.indexOf('.');
  final pattern = dot < 0 ? wanted : '*${wanted.substring(dot)}';
  return names.any(
    (name) =>
        name.tag == GeneralName.host &&
        (name.text == wanted || name.text == pattern),
  );
}

/// The name of [host] in DNS, in small letters and without a dot at its end, or
/// null if it is an address or no name.
String? domainOf(String host) {
  final name = _small(host.codeUnits), end = name.length - 1;
  final domain = name.endsWith('.') ? name.substring(0, end) : name;
  return _isDomain(domain) ? domain : null;
}

/// The bytes of the address [host], or null if it is none.
List<int>? _addressOf(String host) {
  try {
    if (host.contains(':')) {
      // The network card that leads there is no part of the address.
      return Uri.parseIPv6Address(host.split('%').first);
    }
    final address = Uri.parseIPv4Address(host);
    // Others read a number that starts with a zero as an octal one.
    return address.join('.') == host ? address : null;
  } on FormatException {
    return null;
  }
}

/// Whether [name] is one of DNS, in small letters. Many use an underscore,
/// which RFC 5280 does not have. A last label of digits would be of an address.
bool _isDomain(String name) {
  if (name.length > 253) return false;
  var labelStart = 0, isNumber = true;
  for (var i = 0; i < name.length; i++) {
    final unit = name.codeUnitAt(i);
    if (unit == 0x2e) {
      if (i == labelStart || i > labelStart + 63) return false;
      labelStart = i + 1;
      isNumber = true;
      continue;
    }
    if (unit >= 0x30 && unit <= 0x39) continue;
    isNumber = false;
    if (unit >= 0x61 && unit <= 0x7a) continue;
    if (unit != 0x2d && unit != 0x5f) return false;
  }
  final last = name.length - labelStart;
  return last > 0 && last < 64 && !isNumber;
}

/// The limits that a certificate sets for the names of those below it.
///
/// Names of hosts, addresses and directories are compared. A certificate that
/// has a name of another kind for which there is a limit is refused, as RFC
/// 5280 allows.
final class NameConstraints._(
  final List<GeneralName> _permitted,
  final List<GeneralName> _excluded,
) {
  factory(DerReader parts) {
    final permitted = _read(parts.readIf(0xa0));
    final excluded = _read(parts.readIf(0xa1));
    parts.close();
    if (permitted.isEmpty && excluded.isEmpty) throw malformed;
    return ._(permitted, excluded);
  }

  static List<GeneralName> _read(DerReader? trees) {
    final result = <GeneralName>[];
    if (trees == null) return result;
    do {
      final tree = trees.read(Tag.sequence);
      final base = _readGeneralName(tree, 2);
      // Limits are for whole trees: from the minimum zero, without a maximum.
      if (tree.tag == 0x80 && !isSame(tree.value(0x80), const [0])) {
        throw malformed;
      }
      tree.close();
      if (base.tag == GeneralName.host) {
        if (base.value.isNotEmpty && !_isDomain(base.text)) throw malformed;
      } else if (base.tag == GeneralName.address) {
        _checkMask(base.value);
      }
      result.add(base);
    } while (!trees.isEmpty);
    return result;
  }

  /// Checks that the second half of [range] is ones and then zeros.
  static void _checkMask(Uint8List range) {
    var isOpen = true;
    for (var i = range.length ~/ 2; i < range.length; i++) {
      final rest = range[i] ^ 255;
      if (rest & rest + 1 != 0 || !isOpen && rest != 255) throw malformed;
      isOpen = isOpen && rest == 0;
    }
  }

  /// How many bytes [allow] compares for [names] at most.
  int workFor(List<GeneralName> names) {
    int size(List<GeneralName> names) =>
        names.fold(0, (sum, name) => sum + name.value.length + 1);
    return names.length * (size(_permitted) + size(_excluded)) +
        (_permitted.length + _excluded.length) * size(names);
  }

  /// Whether a certificate may have all of [names].
  bool allow(List<GeneralName> names) {
    for (final name in names) {
      for (final base in _excluded) {
        if (base.tag == name.tag && _mayBeWithin(name, base)) return false;
      }
      var isLimited = false, isPermitted = false;
      for (final base in _permitted) {
        if (base.tag != name.tag) continue;
        isLimited = true;
        if (isPermitted = _isWithin(name, base)) break;
      }
      if (isLimited && !isPermitted) return false;
    }
    return true;
  }

  /// Whether all that [name] stands for is certainly within [base].
  static bool _isWithin(GeneralName name, GeneralName base) =>
      switch (name.tag) {
        GeneralName.host =>
          _isPattern(name.text)
              ? _isBelow(name.text.substring(2), base.text)
              : _isDomain(name.text) && _isBelow(name.text, base.text),
        GeneralName.address => _isInRange(name.value, base.value),
        GeneralName.directory => _isInDirectory(name.value, base.value, isSame),
        _ => false,
      };

  /// Whether anything that [name] may stand for may be within [base].
  static bool _mayBeWithin(GeneralName name, GeneralName base) {
    switch (name.tag) {
      case GeneralName.host:
        final text = name.text, limit = base.text;
        if (!_isPattern(text)) return !_isDomain(text) || _isBelow(text, limit);
        final parent = text.substring(2);
        // The star may stand for the first label of the limit.
        final dot = limit.indexOf('.');
        return _isBelow(parent, limit) ||
            dot > 0 && limit.substring(dot + 1) == parent;
      case GeneralName.address:
        return _isInRange(name.value, base.value);
      case GeneralName.directory:
        return _isInDirectory(name.value, base.value, _mayBeSame);
      default:
        return true;
    }
  }

  /// Whether [name] is a star and a domain below it.
  static bool _isPattern(String name) =>
      name.startsWith('*.') && _isDomain(name.substring(2));

  /// Whether [name] is [parent] or has more labels in front of it. All names
  /// are below an empty one.
  static bool _isBelow(String name, String parent) =>
      parent.isEmpty || name == parent || name.endsWith('.$parent');

  static bool _isInRange(Uint8List address, Uint8List range) {
    final length = address.length;
    if (range.length != 2 * length) return false;
    for (var i = 0; i < length; i++) {
      if ((address[i] ^ range[i]) & range[length + i] != 0) return false;
    }
    return true;
  }

  /// Whether the first parts of [name] are all those of [base], as [compare]
  /// finds.
  static bool _isInDirectory(
    Uint8List name,
    Uint8List base,
    bool Function(Uint8List, Uint8List) compare,
  ) {
    final parts = DerReader(name).read(Tag.sequence);
    final wanted = DerReader(base).read(Tag.sequence);
    while (!wanted.isEmpty) {
      if (parts.isEmpty) return false;
      if (!compare(parts.element(), wanted.element())) return false;
    }
    return true;
  }

  /// Whether [part] of a name may mean the same as [other]. Names may differ in
  /// their encoding, in case and in spaces. What is not of ASCII, or has more
  /// than one attribute, is not compared at all.
  static bool _mayBeSame(Uint8List part, Uint8List other) {
    final parts = DerReader(part).read(Tag.set);
    final others = DerReader(other).read(Tag.set);
    final attribute = parts.read(Tag.sequence);
    final wanted = others.read(Tag.sequence);
    if (!parts.isEmpty || !others.isEmpty) return true;
    if (!isSame(attribute.element(), wanted.element())) return false;
    final text = _plainText(attribute), wantedText = _plainText(wanted);
    return text == null || wantedText == null || text == wantedText;
  }

  /// The [text] in small letters without spaces, or null if it has others than
  /// the visible ones of ASCII.
  static String? _plainText(DerReader text) {
    const kinds = [Tag.utf8String, Tag.printableString, Tag.ia5String];
    final tag = text.tag, units = text.value(tag);
    if (!kinds.contains(tag)) return null;
    if (units.any((unit) => unit < 32 || unit > 126)) return null;
    return _small(units.where((unit) => unit != 0x20));
  }
}
