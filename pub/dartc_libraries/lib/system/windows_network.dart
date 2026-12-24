part of 'system.dart';

// What a thread of the system needs to answer a question: its state, the status
// of the answer, the first record, the kind of record, an event, the name and
// zeros.
const _answerStatus = 8;
const _firstAnswer = 16;
const _askedType = 24;
const _answerEvent = 32;
const _askedName = 40;
const _isAsking = 0;
const _isAnswered = 1;
const _isAbandoned = 2;

/// Asks the service of Windows, which knows how each network resolves names. It
/// waits, so that another thread does it.
final class _WindowsQuery(String name, final int _type) extends NameQuery {
  this : super._() {
    final text = wideText(name);
    final event = _newEvent();
    _question = allocateMemory(_askedName + text.length);
    store64(_question, _isAsking);
    store64(_question + _askedType, _type);
    store64(_question + _answerEvent, event);
    for (var at = 0; at < text.length; at += 2) {
      store16(_question + _askedName + at, text.getUint16(at));
    }
    file = _own(_openRecord(_questionKind, _question, event));
    const takesLong = 0x10;
    _queueWork(
      codeForThreads<Uint32 Function(IntPtr)>(_answer),
      _question,
      takesLong,
    );
  }

  var _question = 0;

  @override
  int file = -1;

  @override
  bool get awaitsWriting => false;

  @override
  int get nanosecondsLeft => -1;

  static int _answer(int question) {
    final status = _queryNames(
      question + _askedName,
      loadInt64(question + _askedType),
      0,
      0,
      question + _firstAnswer,
      0,
    );
    store64(question + _answerStatus, status);
    if (compareExchange(question, _isAsking, _isAnswered) == _isAsking) {
      _setEvent(loadInt64(question + _answerEvent));
    } else {
      _closeHandle(loadInt64(question + _answerEvent));
      _freeQuestion(question);
    }
    return 0;
  }

  /// Leaves the event to the thread that still asks, and gives the state of the
  /// [question] before.
  static int _leave(int question) {
    final event = loadInt64(question + _answerEvent);
    final state = compareExchange(question, _isAsking, _isAbandoned);
    if (state == _isAnswered) _closeHandle(event);
    return state;
  }

  static void _freeQuestion(int question) {
    const all = 1;
    if (loadInt64(question + _answerStatus) == 0) {
      _freeNames(loadInt64(question + _firstAnswer), all);
    }
    freeMemory(question);
  }

  @override
  void proceed() {
    if (compareExchange(_question, _isAnswered, _isAnswered) != _isAnswered) {
      return;
    }
    const noSuchName = 9003;
    const noRecord = 9501;
    final status = loadInt64(_question + _answerStatus);
    if (status == 0) {
      _takeRecords(loadInt64(_question + _firstAnswer));
    } else if (status != noSuchName && status != noRecord) {
      failure = NameQuery._noAnswer;
    }
    _finish();
  }

  /// Takes a list of `DNS_RECORDW`.
  void _takeRecords(int first) {
    const data = 32;
    for (var at = first; at != 0; at = loadInt64(at)) {
      if (loadUint16(at + 16) != _type) continue;
      if (_type == NameRecord.pointer) {
        name = _wideTextAt(loadInt64(at + data));
      } else {
        final size = _type == NameRecord.ipv4 ? 4 : 16;
        _take(_type, .at(at + data, size), 0, size);
      }
    }
  }

  @override
  void close() {
    if (_question == 0) return;
    if (closeFile(file) == _isAnswered) _freeQuestion(_question);
    _question = 0;
  }
}

List<InterfaceEntry> _windowsInterfaces() {
  const onlyUnicast = 0xe;
  const tooSmall = 111;
  final size = Bytes(4)..set32(0, 1 << 14);
  while (true) {
    final memory = allocateMemory(size.getUint32(0));
    final error = _adapterAddresses(0, onlyUnicast, 0, memory, addressOf(size));
    final entries = error == 0
        ? _readAdapters(memory)
        : const <InterfaceEntry>[];
    freeMemory(memory);
    if (error != tooSmall) return entries;
  }
}

/// Reads a list of `IP_ADAPTER_ADDRESSES` with a list of addresses in each.
List<InterfaceEntry> _readAdapters(int first) {
  const isInUse = 1;
  const loopback = 24;
  return [
    for (var at = first; at != 0; at = loadInt64(at + 8))
      if (loadInt32(at + 104) == isInUse)
        for (
          var entry = loadInt64(at + 24);
          entry != 0;
          entry = loadInt64(entry + 8)
        )
          if (_addressAt(loadInt64(entry + 16)) case final address?)
            _interfaceOf(
              address,
              name: _wideTextAt(loadInt64(at + 72)),
              index: loadUint32(at + (address.family == .ipv4 ? 4 : 108)),
              prefixLength: loadUint8(entry + 56),
              isLoopback: loadUint32(at + 100) == loopback,
            ),
  ];
}

InterfaceEntry _interfaceOf(
  SocketAddress address, {
  required String name,
  required int index,
  required int prefixLength,
  required bool isLoopback,
}) {
  Bytes? broadcast;
  if (address.family == .ipv4 && !isLoopback) {
    broadcast = Bytes(4);
    for (var i = 0; i < 4; i++) {
      final host = 0xff >> (prefixLength - 8 * i).clamp(0, 8);
      broadcast.set8(i, address.address.getUint8(i) | host);
    }
  }
  return InterfaceEntry(
    name,
    index,
    address,
    prefixLength,
    broadcast,
    isLoopback: isLoopback,
  );
}
