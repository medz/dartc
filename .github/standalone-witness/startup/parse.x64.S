.text
.p2align 4
.globl parse
.type parse,@function
parse:
  xor %r8d,%r8d
  xor %r10d,%r10d
  movzbl (%rdi),%ecx
  cmp $45,%ecx
  sete %r8b
  je .Lsign
  cmp $43,%ecx
  jne .Lprefix
.Lsign:
  inc %rdi
  movzbl (%rdi),%ecx
.Lprefix:
  cmp $48,%ecx
  jne .Ldecimal
  movzbl 1(%rdi),%eax
  or $32,%eax
  cmp $120,%eax
  je .Lhex
.Ldecimal:
  movabs $922337203685477580,%r9
  lea 7(%r8),%r11d
.Ldigit:
  sub $48,%ecx
  cmp $9,%ecx
  ja .Lbad
  cmp %r9,%r10
  jb .Lten
  ja .Lbad
  cmp %r11d,%ecx
  ja .Lbad
.Lten:
  lea (%r10,%r10,4),%rax
  lea (%rcx,%rax,2),%r10
  inc %rdi
  movzbl (%rdi),%ecx
  test %ecx,%ecx
  jnz .Ldigit
  jmp .Lend
.Lhex:
  add $2,%rdi
  movzbl (%rdi),%ecx
.Lsixteen:
  mov %r10,%rax
  shr $60,%rax
  jnz .Lbad
  lea -48(%rcx),%eax
  cmp $9,%eax
  jbe .Laccept
  or $32,%ecx
  sub $97,%ecx
  cmp $5,%ecx
  ja .Lbad
  lea 10(%rcx),%eax
.Laccept:
  shl $4,%r10
  or %rax,%r10
  inc %rdi
  movzbl (%rdi),%ecx
  test %ecx,%ecx
  jne .Lsixteen
.Lend:
  test %r8b,%r8b
  jz .Lstore
  neg %r10
.Lstore:
  mov %r10,(%rsi)
  mov $1,%eax
  ret
.Lbad:
  xor %eax,%eax
  ret
.size parse,.-parse
.section .note.GNU-stack,"",%progbits
