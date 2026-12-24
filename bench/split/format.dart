import 'package:analyzer/dart/analysis/utilities.dart';

int declarations(String path) => parseFile(
  path: path,
  featureSet: .latestLanguageVersion(),
).unit.declarations.length;
