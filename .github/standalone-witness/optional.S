.text
.globl _start
.weak sample
.weak dlsym
.weak dlopen
.weak dlclose
.weak __libc_start_main
// One bit for each available process address and one for a loader-supplied
// process finalizer. The no-loader case has zero-initialized weak slots.
#ifdef __aarch64__
.macro available name, shift
  adrp x1, :got:\name
  ldr x1, [x1, :got_lo12:\name]
  cmp x1, #0
  cset x2, ne
  orr x19, x19, x2, lsl #\shift
.endm
_start:
  mov x20, x0
  mov x19, xzr
  available sample,0
  available dlsym,1
  available dlopen,2
  available dlclose,3
  available __libc_start_main,4
  cbz x20, 1f
  orr x19,x19,#32
  tst x19,#16
  b.eq 1f
  blr x20
1:mov x0,x19
  mov x8,#94
  svc #0
#else
.macro available name, shift
  cmpq $0, \name@GOTPCREL(%rip)
  setne %al
  movzbl %al, %eax
  shl $\shift, %eax
  or %eax, %ebx
.endm
_start:
  xor %ebx,%ebx
  available sample,0
  available dlsym,1
  available dlopen,2
  available dlclose,3
  available __libc_start_main,4
  test %rdx, %rdx
  je 1f
  or $32,%ebx
  test $16, %ebx
  jz 1f
  call *%rdx
1:mov %ebx,%edi
  mov $231,%eax
  syscall
#endif
.section .note.GNU-stack,"",%progbits
