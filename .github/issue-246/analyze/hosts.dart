import 'common.dart';

final index = Csv('hosts', [
  'host',
  'suite',
  'CPU',
  'logical',
  'kernel',
  'virtualization_reported',
  'clang',
  'SDK',
  'run',
  'job',
  'controller',
  'archive',
  'zip_B',
  'zip_sha256',
  'seed_sha256',
  'driver_sha256',
  'compiler_sha256',
  'compiler_B',
  'driver_ns',
  'driver_peak_B',
  'first_stage_s',
  'self_stage_s',
  'build_wall_ns',
  'build_peak_B',
  'user_us',
  'system_us',
  'minor_faults',
]);
const entry =
    '2980855bdc235b0083671575794302f61283164d1a05c6799e812decf1a93de1';
final products = <String, String>{};
void collect(Sample sample, Row campaign) {
  final data = sample.text('prepare.log');
  String field(String pattern) =>
      RegExp(pattern, multiLine: true).firstMatch(data)![1]!.trim();
  final mac = sample.host == 'macos-arm64';
  final cpu = field(
    mac ? r'^machdep.cpu.brand_string: (.+)$' : r'^Model name:\s+(.+)$',
  );
  final logical = field(mac ? r'^hw.logicalcpu: (\d+)$' : r'^\+ nproc\n(\d+)$');
  final os = field(r'^\+ uname -smr\n(.+)$');
  final hyper = RegExp(
    r'^Hypervisor vendor:\s+(.+)$',
    multiLine: true,
  ).firstMatch(data)?[1];
  final clang = field(r'^((?:Apple|Ubuntu) clang version .+)$');
  final sdk = field(r'^Dart SDK version: (\S+)');
  final driver = field(r'^([a-f0-9]{64})  build/dartc-build$');
  final binary = field(r'^([a-f0-9]{64})  build/dartc$');
  final bytes = field(r'^\s*(\d+) build/dartc$');
  final seed = field(r'^([a-f0-9]{64})  build/seed/dartc$');
  final previous = products.putIfAbsent(sample.host, () => binary);
  require(
    previous == binary &&
        data.contains('$entry  .dart_tool/dartc/$entry/main.dart') &&
        data.contains('5e030b9d101001b87228c2665f2892d896f8da4c') &&
        data.contains('79a552d759aae79ecfb1ba441e82e7edcefc87fd') &&
        data.contains('ca8d87ebda0b7e90c61ad98346f87fd38abcedcf') &&
        data.contains('6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b') &&
        digest('${sample.path}/pubspec.lock') ==
            'ec97898b138a28d85a282379e31178b0731d6d3d20b3c3746aa30237e50248b7',
    [sample.host, previous, binary],
  );
  final clocks = RegExp(
    r'^dartc-time (.*)$',
    multiLine: true,
  ).allMatches(data).map((r) => r[1]!.split(' ')).toList();
  final stages = RegExp(
    r'^Built build/dartc: .* in (\S+) s\.',
    multiLine: true,
  ).allMatches(data).map((r) => r[1]!).toList();
  final zip = (campaign['artifacts'] as List).cast<Row>().singleWhere(
    (r) => r['name'] == sample.path.split('/').last,
  );
  require(clocks.length == 2 && stages.length == 2, [
    sample.path,
    clocks,
    stages,
  ]);
  final job = (campaign['jobs'] as List).cast<Row>().singleWhere(
    (e) => e['job'] == sample.job,
  );
  index.add([
    sample.host,
    sample.suite,
    cpu,
    logical,
    os,
    hyper ?? (mac ? 'Apple VM' : 'not advertised'),
    clang,
    sdk,
    job['run'],
    sample.job,
    job['control'],
    zip['id'],
    zip['size_in_bytes'],
    zip['digest'].split(':').last,
    seed,
    driver,
    binary,
    bytes,
    ...clocks.first.take(2),
    ...stages,
    ...clocks.last,
  ]);
}

void inventory({bool complete = false, Reader read = hosts}) {
  for (final campaign in manifest) {
    for (final host in read(campaign['name'], complete: complete)) {
      collect(host, campaign);
    }
  }
  index.save();
  print(products);
}

void main(List<String> args) {
  inventory(complete: args.contains('complete'));
}
