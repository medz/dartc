.text
.p2align 4
.globl move_bytes
.type move_bytes,@function
move_bytes:
  mov %rdi,%rax
  mov %rdx,%rcx
  mov %rdi,%rdx
  sub %rsi,%rdx
  je 4f
  cmp %rcx,%rdx
  jae 5f
  jmp 2f
1:movups (%rsi,%rcx),%xmm0
  movups 16(%rsi,%rcx),%xmm1
  movups %xmm1,16(%rdi,%rcx)
  movups %xmm0,(%rdi,%rcx)
2:sub $32,%rcx
  jae 1b
  and $31,%ecx
  je 4f
3:dec %rcx
  movb (%rsi,%rcx),%dl
  movb %dl,(%rdi,%rcx)
  jne 3b
4:ret
5:
#ifndef STREAM
  jmp 7f
6:movups (%rsi),%xmm0
  movups 16(%rsi),%xmm1
  movups %xmm0,(%rdi)
  movups %xmm1,16(%rdi)
  add $32,%rsi
  add $32,%rdi
7:sub $32,%rcx
  jae 6b
  and $31,%ecx
#endif
  rep movsb
  ret
.size move_bytes,.-move_bytes
.section .note.GNU-stack,"",%progbits
