.text
.globl runSum
runSum:
#ifdef FIXED_FACTOR
  imul $(FIXED_FACTOR),%edi,%eax
  add $(FIXED_BIAS),%eax
  and $0x7fffffff,%eax
#else
  mov %rdi,%rax
  test %rsi,%rsi
  jle 2f
  xor %ecx,%ecx
1:
  imul $31,%rax,%rax
  add %rcx,%rax
  inc %rcx
  and $0x7fffffff,%eax
  cmp %rsi,%rcx
  jl 1b
2:
#endif
  ret
.section .note.GNU-stack,"",@progbits
