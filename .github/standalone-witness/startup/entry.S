// Bare Linux entry. The executable has no PLT, constructors or TLS.
.text
.globl _start
.globl raw_write
.globl raw_wait
.globl raw_ignore
_start:
#ifdef __aarch64__
  mov x29, #0
  ldr x0, [sp]
  add x1, sp, #8
  bl main
  mov x8, #94
  svc #0
  brk #0
raw_write:
  mov x8, #64
  b kernel
raw_wait:
  mov x8, #73
  b kernel
raw_ignore:
  mov x8, #134
kernel:
  svc #0
  ret
#else
  xor %ebp, %ebp
  mov (%rsp), %rdi
  lea 8(%rsp), %rsi
  call main
  mov %eax, %edi
  mov $231, %eax
  syscall
  ud2
raw_write:
  mov $1, %eax
  jmp kernel
raw_wait:
  mov $271, %eax
  jmp args
raw_ignore:
  mov $13, %eax
args:
  mov %rcx, %r10
kernel:
  syscall
  ret
#endif
.section .note.GNU-stack,"",%progbits
