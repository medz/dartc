.text
.p2align 4
.globl transfer
.type transfer,@function
transfer:
  mov %rdi,%rax
#if FILL
  movd %esi,%xmm0
  punpcklbw %xmm0,%xmm0
  pshuflw $0,%xmm0,%xmm0
  pshufd $0,%xmm0,%xmm0
#endif
  cmp $32,%rdx
  jb .L16
.L32:
#if FILL
  movdqu %xmm0,16(%rdi)
#else
  movdqu (%rsi),%xmm0
  movdqu 16(%rsi),%xmm1
  add $32,%rsi
  movdqu %xmm1,16(%rdi)
#endif
  movdqu %xmm0,(%rdi)
  add $32,%rdi
  sub $32,%rdx
  cmp $32,%rdx
  jae .L32
.L16:
  test $16,%dl
  jz .L8
#if !FILL
  movdqu (%rsi),%xmm0
  add $16,%rsi
#endif
  movdqu %xmm0,(%rdi)
  add $16,%rdi
.L8:
  test $8,%dl
  jz .L4
#if !FILL
  movq (%rsi),%xmm0
  add $8,%rsi
#endif
  movq %xmm0,(%rdi)
  add $8,%rdi
.L4:
  test $4,%dl
  jz .L2
#if !FILL
  movd (%rsi),%xmm0
  add $4,%rsi
#endif
  movd %xmm0,(%rdi)
  add $4,%rdi
.L2:
#if FILL
  movd %xmm0,%ecx
#endif
  test $2,%dl
  jz .L1
#if !FILL
  movw (%rsi),%cx
  add $2,%rsi
#endif
  movw %cx,(%rdi)
  add $2,%rdi
.L1:
  test $1,%dl
  jz .Ldone
#if !FILL
  movb (%rsi),%cl
#endif
  movb %cl,(%rdi)
.Ldone:
  ret
.size transfer,.-transfer
.section .note.GNU-stack,"",@progbits
