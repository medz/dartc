const packedPageMagic = 0x32504744;
const packedPageShift = 14;
const packedPageBytes = 1 << packedPageShift;
const pageGroupCount = 3;
const pageDirectoryOffset = 24;
const pageGroupRecordBytes = 12;
const pageMapOffset =
    pageDirectoryOffset + pageGroupCount * pageGroupRecordBytes;
