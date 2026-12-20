.text
.p2align 4
.globl move_bytes
.type move_bytes,@function
move_bytes:
  movq %rdi,%rax
  movq %rdi,%r8
  subq %rsi,%r8
  cmpq %rdx,%r8
  jae .Lup
  cmpq $32,%rdx
  jb .Lrest
.Ldown:
  subq $32,%rdx
  movdqu (%rsi,%rdx),%xmm0
  movdqu 16(%rsi,%rdx),%xmm1
  movdqu %xmm1,16(%rdi,%rdx)
  movdqu %xmm0,(%rdi,%rdx)
  cmpq $32,%rdx
  jae .Ldown
.Lrest:
  testq %rdx,%rdx
  jz .Ldone
.Lbyte:
  decq %rdx
  movb (%rsi,%rdx),%cl
  movb %cl,(%rdi,%rdx)
  jnz .Lbyte
.Ldone:
  ret
.Lup:
  cmpq $32,%rdx
  jb .Lend
.Lloop:
  movdqu (%rsi),%xmm0
  movdqu 16(%rsi),%xmm1
  movdqu %xmm0,(%rdi)
  movdqu %xmm1,16(%rdi)
  addq $32,%rdi
  addq $32,%rsi
  subq $32,%rdx
  cmpq $32,%rdx
  jae .Lloop
.Lend:
  movq %rdx,%rcx
  rep movsb
  ret
.size move_bytes,.-move_bytes
.section .note.GNU-stack,"",%progbits
