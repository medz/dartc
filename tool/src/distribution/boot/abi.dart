import 'package:dartc_compiler/lir.dart';

import 'kernel.dart';

final sigs = <String, LirSignature>{
  'dladdr': LirSignature([ptr, ptr], word),
  'realpath': LirSignature([ptr, ptr], ptr),
  'strrchr': LirSignature([ptr, word], ptr),
  'fopen': LirSignature([ptr, ptr], ptr),
  'fclose': LirSignature([ptr], word),
  'fread': LirSignature([ptr, word, word, ptr], word),
  'fgetc': LirSignature([ptr], word),
  'ferror': LirSignature([ptr], word),

  'pthread_once': LirSignature([ptr, ptr], word),
  'malloc': LirSignature([word], ptr),
  'free': LirSignature([ptr]),
  'strdup': LirSignature([ptr], ptr),
  'strlen': LirSignature([ptr], word),
  'getpagesize': LirSignature([], word),
  'mprotect': LirSignature([ptr, word, word], word),
};

extension BootOps on LirBlock {
  LirValue addressOf(String s) => add(SymbolAddress(s));
  LirValue call(String s, List<LirValue> a) => add(Call(s, sigs[s]!, a));
  LirValue isNull(LirValue p) => add(Compare(.eq, this.num(p), c(0)));
}
