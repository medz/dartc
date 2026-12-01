/// Where the collector's own state is, or 0 before the first allocation.
int heap = 0;

// Offsets shared by marking, sweeping and weak processing.
const flagsOffset = 4, fixedBit = 4;
const outsideOffset = 56, queueOffset = 64, weakOffset = 56;
const nativesOffset = 104, drainingOffset = 2392, sweepMaskOffset = 2400;
