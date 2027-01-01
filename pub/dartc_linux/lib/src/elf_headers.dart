part of '../dartc_linux.dart';

/// What tells a loader and the tools of the parts of an image: its segments
/// and its sections.
extension on _ElfImage {
  void _writeSegments(ByteWriter out) {
    const load = 1, dynamic = 2, interpreter = 3, note = 4, headers = 6;
    const thread = 7;
    const stack = 0x6474e551, constantAfter = 0x6474e552;
    const execute = 1, write = 2, read = 4;
    void segment(int type, int flags, ElfPart part, {int? memory, int? align}) {
      writeElfSegment(
        out,
        type: type,
        flags: flags,
        offset: part.offset,
        address: part.address,
        fileBytes: part.bytes,
        memoryBytes: memory ?? part.bytes,
        alignment: align ?? layout.pageBytes,
      );
    }

    final constant = _constantSegment;
    final constantBytes = layout.constantEnd - constant.address;
    if (entry != null) {
      const start = ElfHeaders.fileBytes;
      final bytes = layout.segmentCount * ElfHeaders.segmentBytes;
      segment(headers, read, ElfPart(start, start, bytes), align: 8);
      if (_interpreted) segment(interpreter, read, layout['interp'], align: 1);
    }
    if (!layout.sharedPage) segment(load, read, layout.headers);
    segment(note, read, layout['note'], align: 4);
    segment(
      load,
      read | execute,
      layout.sharedPage ? ElfPart(0, 0, layout.code.end) : layout.code,
    );
    if (_hasConstant) {
      // Uninitialized data can start immediately after the sealed pages.
      final tail = _dataSegment ? 0 : data.memoryBytes;
      segment(load, read | write, constant, memory: constantBytes + tail);
    }
    if (_dataSegment) {
      final part = layout.data;
      segment(
        load,
        read | write,
        part.bytes == 0 ? ElfPart(0, part.address, 0) : part,
        memory: data.memoryBytes,
      );
    }
    if (!_standalone) {
      segment(dynamic, read | write, layout['dynamic'], align: 8);
    }
    if (_hasThreadSegment) {
      // The words start with zero, so the file has none.
      segment(thread, read, ElfPart(0, 0, 0), memory: threadBytes, align: 8);
    }
    segment(stack, read | write, ElfPart(0, 0, 0), align: 16);
    if (_hasConstant) {
      segment(constantAfter, read, constant, memory: constantBytes, align: 1);
    }
  }

  void _tables() {
    const program = 1, strings = 3, relocations = 4, hash = 5;
    const note = 7, symbols = 11, allocate = 2;
    if (_interpreted) {
      file.section(
        '.interp',
        program,
        allocate,
        layout['interp'],
        alignment: 1,
      );
    }
    final buildId = layout['note'];
    file.section('.note.gnu.build-id', note, allocate, buildId, alignment: 4);
    if (!_standalone) {
      file.section('.hash', hash, allocate, layout['hash'], link: '.dynsym');
      file.section(
        '.dynsym',
        symbols,
        allocate,
        layout['dynsym'],
        link: '.dynstr',
        info: 1,
        entryBytes: elfSymbolBytes,
      );
      file.section(
        '.dynstr',
        strings,
        allocate,
        layout['dynstr'],
        alignment: 1,
      );
      file.section(
        '.rela.dyn',
        relocations,
        allocate,
        layout['rela'],
        link: '.dynsym',
        entryBytes: ElfHeaders.relocationBytes,
      );
      if (_versions.isNotEmpty) {
        file.section(
          '.gnu.version',
          0x6fffffff,
          allocate,
          layout['versym'],
          link: '.dynsym',
          entryBytes: 2,
          alignment: 2,
        );
        file.section(
          '.gnu.version_r',
          0x6ffffffe,
          allocate,
          layout['verneed'],
          link: '.dynstr',
          info: _versions.libraryCount,
          alignment: 8,
        );
      }
    } else if (_fixups.isNotEmpty) {
      file.section('.relative', program, allocate, layout['relative']);
    }
  }

  void _loadedSections() {
    const program = 1, dynamic = 6, noBits = 8;
    const write = 1, allocate = 2, execute = 4;
    _tables();
    void region(String name, ElfPart part, int flags, int alignment) => file
        .section(name, program, allocate | flags, part, alignment: alignment);
    if (!_standalone || layout['constants'].bytes != 0) {
      region('.rodata', layout['constants'], 0, layout.constantAlignment);
    }
    region('.text', layout.code, execute, layout.alignment);
    if (!_standalone) {
      file.section(
        '.dynamic',
        dynamic,
        allocate | write,
        layout['dynamic'],
        link: '.dynstr',
        entryBytes: 16,
      );
      file.section('.got', program, allocate | write, layout['slots']);
    }
    if (_hasConstant) {
      region(
        '.data.rel.ro',
        layout['constObjects'],
        write,
        layout.objectAlignment,
      );
    }
    if (!_standalone || _hasData) {
      region('.data', layout.data, write, layout.dataAlignment);
    }
    if (backedBytes < data.memoryBytes) {
      final end = layout.data;
      file.section(
        '.bss',
        noBits,
        allocate | write,
        ElfPart(end.end, end.addressEnd, data.memoryBytes - end.bytes),
        alignment: layout.dataAlignment.gcd(backedBytes),
      );
    }
  }
}
