import 'dart:io';

import 'package:markdown/markdown.dart';

/// Renders the documentation comments of some official libraries to HTML, as
/// documentation generators do.
void main() {
  var comments = 0, characters = 0;
  for (final library in ['async', 'collection', 'convert', 'core']) {
    final paths = [
      for (final entity in Directory('src/sdk/std/lib/$library').listSync())
        if (entity.path.endsWith('.dart')) entity.path,
    ]..sort();
    for (final path in paths) {
      final comment = <String>[];
      for (final line in File(path).readAsLinesSync()) {
        final text = line.trimLeft();
        if (text.startsWith('///')) {
          comment.add(text.length > 3 ? text.substring(4) : '');
        } else if (comment.isNotEmpty) {
          final html = markdownToHtml(
            comment.join('\n'),
            extensionSet: ExtensionSet.gitHubWeb,
          );
          comments++;
          characters += html.length;
          comment.clear();
        }
      }
    }
  }
  print('$comments comments, $characters characters');
}
