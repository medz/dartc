/// Certificates of [RFC 5280](https://www.rfc-editor.org/rfc/rfc5280).
library;

import 'dart:typed_data';

import 'der.dart';
import 'names.dart';
import 'public_key.dart';

/// A certificate, whose signature nobody has checked yet.
///
/// Its bytes come from the other side. Reading them throws `TlsFailure` if they
/// are not what RFC 5280 says, and takes time in proportion to their number.
final class Certificate._(
  final Uint8List bytes, {

  /// What the signature covers.
  required final Uint8List signed,

  /// How the certificate is signed, or null if that cannot be trusted.
  required final SignatureAlgorithm? algorithm,
  required final Uint8List signature,

  /// Who signed, and whose key this is, as encoded names.
  required final Uint8List issuer,
  required final Uint8List subject,

  /// The first and the last second in which the certificate holds, since 1970.
  required final int start,
  required final int end,

  /// The encoded key, which is also what tells two keys of a name apart.
  required final Uint8List keyInformation,
}) {
  /// Whether an extension asks for something that is not known here.
  var asksForUnknown = false;

  /// Whether the key may sign certificates, and how many may lie between this
  /// one and that of a server.
  var isAuthority = false;
  int? pathLength;

  /// What the key may be used for, or null if it is for everything.
  int? _usage;

  /// Whether the certificate, or one that it signs, may be that of a server, and
  /// that of a client.
  var isForServers = true, isForClients = true;

  /// The names of the owner besides [subject].
  var names = const <GeneralName>[];

  /// What limits the names of the certificates that this one signs.
  NameConstraints? constraints;

  factory(Uint8List bytes) {
    final file = DerReader(bytes), parts = file.read(Tag.sequence);
    file.close();
    final signed = parts.element(Tag.sequence);
    final identifier = parts.element(Tag.sequence);
    final signature = parts.bits();
    parts.close();

    final fields = DerReader(signed).read(Tag.sequence);
    final version = _version(fields.readIf(0xa0));
    fields.integer();
    // The signature does not cover the other one.
    if (!isSame(fields.element(Tag.sequence), identifier)) throw malformed;
    final issuer = readName(fields);
    final times = fields.read(Tag.sequence);
    final start = times.time(), end = times.time();
    times.close();
    final certificate = Certificate._(
      bytes,
      signed: signed,
      algorithm: .of(identifier),
      signature: signature,
      issuer: issuer,
      start: start,
      end: end,
      subject: readName(fields),
      keyInformation: fields.element(Tag.sequence),
    );
    if (version > 0) {
      // Numbers that nobody uses.
      for (final tag in [0x81, 0x82]) {
        if (fields.tag == tag) fields.value(tag);
      }
    }
    if (version == 2) {
      if (fields.readIf(0xa3) case final extensions?) {
        certificate._extend(extensions.read(Tag.sequence));
        extensions.close();
      }
    }
    fields.close();
    return certificate;
  }

  /// The key, or null if it cannot be trusted.
  late final key = PublicKey.of(keyInformation);

  /// Whether the owner signed with this or another key of theirs.
  bool get isSelfIssued => isSame(issuer, subject);

  bool get maySign => _allows(0x8000);
  bool get maySignCertificates => _allows(0x400);

  bool _allows(int usage) => _usage == null || _usage! & usage != 0;

  /// What [version] tells, or that of the first version if it is left out.
  static int _version(DerReader? version) {
    if (version == null) return 0;
    final number = version.count(3);
    version.close();
    if (number == 0 || number == 3) throw malformed;
    return number;
  }

  void _extend(DerReader extensions) {
    final seen = Uint8List(256);
    do {
      final extension = extensions.read(Tag.sequence);
      final id = extension.value(Tag.identifier);
      final isCritical = extension.boolean();
      final value = DerReader(extension.value(Tag.octetString));
      extension.close();
      final isStandard = id.length == 3 && id[0] == 0x55 && id[1] == 0x1d;
      final number = isStandard ? id[2] : 0;
      if (isStandard && seen[number]++ > 0) throw malformed;
      switch (number) {
        case 15:
          _usage = value.flags();
        case 17:
          names = readNames(value.read(Tag.sequence));
        case 19:
          final parts = value.read(Tag.sequence);
          isAuthority = parts.boolean();
          if (!parts.isEmpty) pathLength = parts.count(255);
          parts.close();
        case 30:
          constraints = .new(value.read(Tag.sequence));
        case 37:
          _readPurposes(value.read(Tag.sequence));
        case 32:
          final isKnown = _readPolicies(value.read(Tag.sequence));
          asksForUnknown |= isCritical && !isKnown;
        case 33:
          _readPolicyMappings(value.read(Tag.sequence));
        case 36:
          final parts = value.read(Tag.sequence);
          // Any policy will do, unless a certificate asks for one.
          asksForUnknown |= parts.tag == 0x80;
          parts
            ..readIf(0x80)
            ..readIf(0x81)
            ..close();
        case 54:
          value.count(255);
        default:
          asksForUnknown |= isCritical;
          continue;
      }
      value.close();
    } while (!extensions.isEmpty);
  }

  /// Reads the policies that a signer follows, none of which matters here, and
  /// tells whether all that qualifies them is known.
  static bool _readPolicies(DerReader policies) {
    var isKnown = true;
    do {
      final policy = policies.read(Tag.sequence)..value(Tag.identifier);
      if (policy.readIf(Tag.sequence) case final qualifiers?) {
        do {
          final qualifier = qualifiers.read(Tag.sequence);
          final id = qualifier.value(Tag.identifier);
          isKnown &= isSame(id, _statement) || isSame(id, _notice);
          qualifier
            ..element()
            ..close();
        } while (!qualifiers.isEmpty);
      }
      policy.close();
    } while (!policies.isEmpty);
    return isKnown;
  }

  static void _readPolicyMappings(DerReader mappings) {
    do {
      mappings.read(Tag.sequence)
        ..value(Tag.identifier)
        ..value(Tag.identifier)
        ..close();
    } while (!mappings.isEmpty);
  }

  void _readPurposes(DerReader purposes) {
    isForServers = isForClients = false;
    do {
      final id = purposes.value(Tag.identifier);
      final isAny = isSame(id, _anyPurpose);
      isForServers |= isAny || isSame(id, _serverPurpose);
      isForClients |= isAny || isSame(id, _clientPurpose);
    } while (!purposes.isEmpty);
  }
}

/// What a policy may have: the address of a statement, and a notice for users.
const _statement = [0x2b, 6, 1, 5, 5, 7, 2, 1];
const _notice = [0x2b, 6, 1, 5, 5, 7, 2, 2];

const _anyPurpose = [0x55, 0x1d, 0x25, 0];
const _serverPurpose = [0x2b, 6, 1, 5, 5, 7, 3, 1];
const _clientPurpose = [0x2b, 6, 1, 5, 5, 7, 3, 2];
