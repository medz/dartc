import 'package:sass/sass.dart';

/// Compiles a generated stylesheet with variables, mixins, functions, nesting
/// and loops.
void main() {
  final source = StringBuffer();
  for (var i = 0; i < 400; i++) {
    final color = (i * 4999 % 0xffffff).toRadixString(16).padLeft(6, '0');
    source.writeln('\$color$i: #$color;');
    source.writeln('@function size$i(\$x) { @return \$x * ${i % 9 + 1}px; }');
    source.writeln('@mixin box$i(\$x) {');
    source.writeln('  padding: size$i(\$x);');
    source.writeln('  color: mix(\$color$i, white, ${i % 50}%);');
    source.writeln('}');
    source.writeln('.block$i {');
    source.writeln('  @include box$i(2);');
    source.writeln('  .inner { &:hover { margin: size$i(3); } }');
    source.writeln('  @for \$j from 1 through 6 {');
    source.writeln('    .column#{\$j} { width: percentage(\$j / 6); }');
    source.writeln('  }');
    source.writeln('}');
  }
  final css = compileStringToResult(source.toString()).css;
  print('${css.length} characters');
}
