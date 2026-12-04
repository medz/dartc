/// Where the collector's own state is, or 0 before the first allocation.
int heap = 0;

// Offsets shared by marking, sweeping and weak processing.
const outsideOffset = 56, queueOffset = 64, weakOffset = 56;
const nativesOffset = 104, drainingOffset = 2392, sweepMaskOffset = 2400;

// The blocks swept since the last collection, and the shared blocks where
// nothing was kept, which wait for more cells.
const blocksOffset = 0, emptyOffset = 2424;
