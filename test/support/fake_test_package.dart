/// What the program of `dartc test` uses of `package:test`, by package and file.
library;

const _backend = "import 'package:test_api/backend.dart';";

const fakeTest = {
  'test': {'test.dart': 'class Tags {}\nclass Timeout {}\n'},
  'test_api': {
    'backend.dart': '''
class Selector {
  Selector({this.holds = true});
  final bool holds;
  bool evaluate(Object? of) => holds;
}
class Metadata {
  final testOn = Selector();
  final tags = const <String>{};
  final skip = false;
  final String? skipReason = null;
}
class Runtime { static const vm = null; }
class Compiler { static const exe = null; }
class SuitePlatform { SuitePlatform(Object? a, {Object? compiler, Object? os}); }
class Group { final entries = <Object>[]; }
class Test { final name = ''; final metadata = Metadata(); }
''',
    'src/backend/invoker.dart':
        'class Invoker { static T guard<T>(T Function() body) => body(); }',
    'src/backend/declarer.dart':
        '''
$_backend
class Declarer {
  Declarer({Metadata? metadata});
  T declare<T>(T Function() body) => body();
  Group build() => Group();
}
''',
  },
  'test_core': {
    'src/util/io.dart': 'const currentOS = null;',
    'src/runner/plugin/environment.dart':
        'class PluginEnvironment { const PluginEnvironment(); }',
    'src/runner/engine.dart': '''
import 'dart:async';
class Engine {
  final suiteSink = StreamController<Object>();
  Future<bool?> run() async => true;
}
''',
    'src/runner/reporter/failures_only.dart': '''
class FailuresOnlyReporter {
  static void watch(Object engine, StringSink sink,
      {bool? color, bool? printPath, bool? printPlatform}) {}
}
''',
    'src/runner/suite.dart':
        '''
$_backend
class SuiteConfiguration {
  SuiteConfiguration.fromMetadata(this.metadata);
  final Metadata metadata;
  final runSkipped = false;
  SuiteConfiguration merge(SuiteConfiguration other) => other;
  SuiteConfiguration forPlatform(Object platform) => this;
}
''',
    'src/runner/runner_suite.dart':
        '''
$_backend
class RunnerSuite {
  RunnerSuite(Object a, Object b, this.group, Object c);
  final Group group;
  RunnerSuite filter(bool Function(Test) chooses) => this;
}
''',
    'src/runner/configuration.dart':
        '''
$_backend
import 'suite.dart';
class Configuration {
  Configuration.parse(List<String> arguments);
  Configuration.load(String path);
  Configuration merge(Configuration other) => other;
  final chosenPresets = const <String>{}, knownPresets = const <String>{};
  final globalPatterns = const <Pattern>[];
  final includeTags = Selector(), excludeTags = Selector(holds: false);
  final suiteDefaults = SuiteConfiguration.fromMetadata(Metadata());
  T asCurrent<T>(T Function() body) => body();
}
''',
  },
};
