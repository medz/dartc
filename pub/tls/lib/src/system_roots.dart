/// The certificates that the system trusts, where it keeps them in files.
library;

import 'dart:io';

import 'certificate.dart';
import 'der.dart';
import 'pem.dart';
import 'roots.dart';

/// Reads the roots of Linux or Android, without those that are damaged. On
/// other systems only the system can tell whom it trusts. Those that the user
/// turned off in the settings of Android do not count.
///
/// As for OpenSSL, `SSL_CERT_FILE` in [environment] names a file to use in
/// place of that of the system, and `SSL_CERT_DIR` names directories,
/// separated by colons, or by semicolons on Windows. That works on every system.
/// Without [environment], that of the program counts, and the files are read once.
/// What the user turned off is looked up each time.
///
/// Throws an [UnsupportedError] if there are none.
TlsRoots systemRoots({Map<String, String>? environment}) {
  final roots = rootsInFiles(environment);
  if (roots.isEmpty) {
    throw UnsupportedError('The system has no roots in files. Give some.');
  }
  return TlsRoots(roots);
}

/// What [systemRoots] gives, or nothing if there are none.
List<Certificate> rootsInFiles([Map<String, String>? environment]) {
  final roots = environment == null ? _known : _read(environment);
  final refused = _refused;
  return refused == null ? roots : withoutRefused(roots, refused);
}

/// Reading them again for each connection would take as long as the rest.
final _known = List<Certificate>.unmodifiable(_read(Platform.environment));

List<Certificate> _read(Map<String, String> environment) {
  final file = environment['SSL_CERT_FILE'];
  final directories = environment['SSL_CERT_DIR'];
  final roots = <Certificate>[];
  final hasFiles = Platform.isLinux || Platform.isAndroid;
  if (file != null) {
    _addFile(roots, file);
  } else if (hasFiles) {
    // The file and the directories of a system hold the same.
    for (final file in _files) {
      if (_addFile(roots, file)) break;
    }
  }
  if (directories != null) {
    directories
        .split(Platform.isWindows ? ';' : ':')
        .forEach((path) => _addDirectory(roots, path));
  } else if (hasFiles && roots.isEmpty && file == null) {
    for (final directory in _directories) {
      if (_addDirectory(roots, directory)) break;
    }
  }
  return roots;
}

/// Where Android keeps a copy of each root that this user turned off. An app
/// may read it, and those in Java obey it too.
final _refused = () {
  if (!Platform.isAndroid) return null;
  // `Uid:`, a tab and four numbers. That of the user is their start.
  final status = File('/proc/self/status').readAsStringSync();
  final id = status.substring(status.indexOf('Uid:') + 5).split('\t').first;
  final data = Platform.environment['ANDROID_DATA'] ?? '/data';
  return '$data/misc/user/${int.parse(id) ~/ 100000}/cacerts-removed';
}();

/// Those of [roots] of which [directory], if there is one, has no copy.
List<Certificate> withoutRefused(List<Certificate> roots, String directory) {
  if (!Directory(directory).existsSync()) return roots;
  final refused = [
    for (final file in Directory(directory).listSync())
      if (file is File) file.readAsBytesSync(),
  ];
  return [
    for (final root in roots)
      if (!refused.any((one) => isSame(one, root.bytes))) root,
  ];
}

/// Where distributions of Linux keep all roots in one file: Debian and Arch,
/// Fedora, openSUSE, and Alpine.
const _files = [
  '/etc/ssl/certs/ca-certificates.crt',
  '/etc/pki/tls/certs/ca-bundle.crt',
  '/etc/ssl/ca-bundle.pem',
  '/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem',
  '/etc/ssl/cert.pem',
];

/// Where Android keeps a file for each root, from version 14 and before, and
/// Linux.
const _directories = [
  '/apex/com.android.conscrypt/cacerts',
  '/system/etc/security/cacerts',
  '/etc/ssl/certs',
];

/// Adds the certificates in the file [path] to [roots], and tells whether there
/// are any.
bool _addFile(List<Certificate> roots, String path) {
  try {
    final found = certificatesIn(
      File(path).readAsBytesSync(),
      skipsDamaged: true,
    );
    roots.addAll(found);
    return found.isNotEmpty;
  } on FileSystemException {
    return false;
  }
}

/// As [_addFile], for the files in the directory [path] whose names are a hash
/// of eight digits, a point and a number. Others are copies.
bool _addDirectory(List<Certificate> roots, String path) {
  final known = roots.length;
  try {
    for (final FileSystemEntity(:path) in Directory(path).listSync()) {
      final name = path.substring(path.lastIndexOf(Platform.pathSeparator) + 1);
      if (name.indexOf('.') == 8) _addFile(roots, path);
    }
  } on FileSystemException {
    return false;
  }
  return roots.length > known;
}
