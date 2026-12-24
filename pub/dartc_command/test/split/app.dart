// A program whose features are in files of their own. Each argument is a step.
import 'dart:io';
import 'dart:isolate';

import 'editor.dart' deferred as editor;
import 'shapes.dart';
import 'viewer.dart' deferred as viewer;

var _steps = 0;

/// Puts the [module] at its place that arrives while the program runs.
void receive(String module) {
  final path = '${Platform.resolvedExecutable}.features/$module';
  File('$path.new').renameSync(path);
}

Future<void> attempt(String name, Future<void> Function() load) async {
  try {
    await load();
    print('$name loaded');
  } on Exception catch (error) {
    print('$name: ${error.runtimeType}');
  }
}

Future<void> run(String step) async {
  switch (step) {
    case 'editor':
      await attempt('editor', editor.loadLibrary);
    case 'viewer':
      await attempt('viewer', viewer.loadLibrary);
    case 'early':
      try {
        editor.edit('never ${_steps++}');
      } on Error {
        print('not loaded, $_steps steps');
      }
    case 'edit':
      print(editor.edit('step ${_steps++}'));
      print(editor.edits);
    case 'view':
      // The start of the program calls what only the module has.
      final Shape shape = viewer.square(7);
      print('${shape.area} ${shape is Circle} $shape');
      print(viewer.describe([shape, Circle(1)]));
      print(identical(viewer.origin, editor.origin));
      for (var n = 0; n < 2; n++) {
        print(switch (viewer.corner(n)) {
          (String name, int at) => '$name at the int $at',
          (String name, double at) => '$name at the double $at',
          _ => 'none',
        });
      }
      print(viewer.corner(0) == ('origin', 0));
    case 'throw':
      try {
        viewer.fail(3, () => throw FormatException('from the start'));
      } on FormatException catch (error, trace) {
        print(error.message);
        print('$trace'.contains('fail') && '$trace'.contains('run'));
      }
      try {
        viewer.square(-1);
      } on ArgumentError catch (error) {
        print(error.message);
      }
    case 'collect':
      print(editor.fill(200000, (i) => Circle(i)));
    case 'sum':
      print(viewer.mixed(20000000));
    case 'isolates':
      final results = [
        for (var i = 1; i < 5; i++)
          Isolate.run(() async {
            await editor.loadLibrary();
            return editor.fill(20000 * i, (n) => Circle(n));
          }),
      ];
      print(await Future.wait(results));
    default:
      receive(step.substring(1));
  }
}

Future<void> main(List<String> steps) async {
  print('started');
  for (final step in steps) {
    await run(step);
  }
}
