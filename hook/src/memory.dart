import 'dart:ffi';

int load8(int address) => Pointer<Uint8>.fromAddress(address).value;
void store8(int address, int value) =>
    Pointer<Uint8>.fromAddress(address).value = value;

int load16(int address) => Pointer<Uint16>.fromAddress(address).value;
void store16(int address, int value) =>
    Pointer<Uint16>.fromAddress(address).value = value;

int load32(int address) => Pointer<Uint32>.fromAddress(address).value;
void store32(int address, int value) =>
    Pointer<Uint32>.fromAddress(address).value = value;

int load64(int address) => Pointer<Uint64>.fromAddress(address).value;
void store64(int address, int value) =>
    Pointer<Uint64>.fromAddress(address).value = value;

@Native<Pointer<Uint8> Function(Size)>(symbol: 'malloc')
external Pointer<Uint8> allocateBytes(int length);

@Native<Pointer<Uint8> Function(Size, Size)>(symbol: 'calloc')
external Pointer<Uint8> allocateZeroBytes(int count, int size);

@Native<Void Function(Pointer<Uint8>)>(symbol: 'free')
external void freeBytes(Pointer<Uint8> block);
