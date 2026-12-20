.text
.globl exercise
.p2align 4
exercise:
  pushq %r13
  pushq %r12
  pushq %rbx
  testq %rdi,%rdi
  jle .Ldone
  movq %rdi,%r13
.Lnext:
  movl $32,%edi
  call take
  movq %rax,%r12
  movl $48,%edi
  call take
  movq %rax,%rbx
  movq %r12,%rdi
  call give
  movq %rbx,%rdi
  call give
  decq %r13
  jne .Lnext
.Ldone:
  xorl %eax,%eax
  popq %rbx
  popq %r12
  popq %r13
  ret
.section .note.GNU-stack,"",@progbits
