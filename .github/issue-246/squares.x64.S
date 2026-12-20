.text
.globl squares
.type squares,@function
squares:
  leaq 1(%rdi),%rax
  imulq %rdi,%rax
  shrq $1,%rax
  leaq 1(%rdi,%rdi),%r8
  movq %rax,%r9
  xorl %edx,%edx
  movl $3,%ecx
  divq %rcx
  testq %rdx,%rdx
  jz 1f
  movq %r8,%rax
  movq %r9,%r8
  xorl %edx,%edx
  divq %rcx
1:
  imulq %r8,%rax
  ret
.size squares, .-squares
.section .note.GNU-stack,"",@progbits
