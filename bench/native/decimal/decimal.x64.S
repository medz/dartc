.text
.p2align 4
.globl parse
parse:
  movzbl (%rdi),%ecx
  xor %r11d,%r11d
  cmp $45,%ecx
  sete %r11b
  je 1f
  cmp $43,%ecx
  jne 2f
1:
  inc %rdi
  movzbl (%rdi),%ecx
2:
  cmp $48,%ecx
  jne 3f
  movzbl 1(%rdi),%edx
  or $32,%edx
  cmp $120,%edx
  jne 3f
  add $2,%rdi
  movzbl (%rdi),%ecx
  mov $16,%r10d
  movabs $0x0fffffffffffffff,%r8
  mov $15,%r9d
  jmp 4f
3:
  mov $10,%r10d
  movabs $922337203685477580,%r8
  lea 7(%r11),%r9d
4:
  xor %eax,%eax
5:
  lea -48(%rcx),%edx
  cmp $9,%edx
  ja 8f
6:
  cmp %r8,%rax
  ja 9f
  jb 7f
  cmp %r9d,%edx
  ja 9f
7:
  imul %r10,%rax
  add %rdx,%rax
  inc %rdi
  movzbl (%rdi),%ecx
  test %ecx,%ecx
  jnz 5b
  test %r11d,%r11d
  jz 10f
  neg %rax
10:
  mov %rax,(%rsi)
  mov $1,%eax
  ret
8:
  cmp $16,%r10d
  jne 9f
  or $32,%ecx
  sub $97,%ecx
  cmp $5,%ecx
  ja 9f
  lea 10(%rcx),%edx
  jmp 6b
9:
  xor %eax,%eax
  ret

.p2align 4
.globl digits
digits:
  mov $0xcccccccd,%r8d
  mov %edi,%eax
  dec %rsi
  movb $10,(%rsi)
1:
  mov %eax,%edx
  imul %r8,%rdx
  shr $35,%rdx
  lea (%rdx,%rdx,4),%ecx
  add %ecx,%ecx
  sub %ecx,%eax
  add $48,%al
  dec %rsi
  movb %al,(%rsi)
  mov %edx,%eax
  test %eax,%eax
  jne 1b
  mov %rsi,%rax
  ret
.section .note.GNU-stack,"",@progbits
