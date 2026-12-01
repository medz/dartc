import 'package:dartc/compiler_api.dart' show TlsProvider;
import 'package:dartc_compiler/native.dart';
import 'package:dartc_compiler/source.dart';

/// The standard libraries for [target], made of [files]. [environment] is what
/// programs can ask for, besides what the compiler tells them.
SdkSources sdkFor(
  Target target,
  SdkFiles files, {
  TlsProvider tlsProvider = .system,
  Map<String, String> environment = const {},
}) => SdkSources(
  files,
  systems: [target.system.name, target.label, '${tlsProvider.name}Tls'],
  declared: environment,
);
