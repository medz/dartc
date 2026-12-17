.intel_syntax noprefix
.text
.p2align 4
.macro save
  push rbx
  push r12
  push r13
  push r14
  push r15
  mov r12,rdi
  mov r13,rsi
.endm
.macro restore
  pop r15
  pop r14
  pop r13
  pop r12
  pop rbx
  ret
.endm
.macro more
#ifdef WHOLE
  mov rdi,r12
  call refill
#else
  mov rdx,[r12+16]
  mov [rdx],r14
  add rdx,8
  mov [r12+16],rdx
  mov rdi,r12
  call refill
  sub QWORD PTR [r12+16],8
#endif
.endm

.globl build
build:
  save
#ifndef WIDE
  xor r14d,r14d
  xor r15d,r15d
  test r13,r13
  jz .Ldone
.Lpart:
#ifdef WHOLE
  mov rbx,r13
  mov rsi,r13
#else
  lea rbx,[r15+2730]
  cmp rbx,r13
  cmovg rbx,r13
  mov rsi,rbx
  sub rsi,r15
#endif
  imul rsi,rsi,24
  mov rax,[r12]
  lea rcx,[rax+rsi]
  cmp rcx,[r12+8]
  ja .Lrequest
.Lready:
  mov [r12],rcx
.Llink:
  inc r15
  mov QWORD PTR [rax],1
#ifdef LINKS
  mov [rax+8],r14
  mov [rax+16],r15
#else
  mov [rax+8],r15
  mov [rax+16],r14
#endif
  mov r14,rax
  add rax,24
  cmp r15,rbx
  jne .Llink
#ifndef WHOLE
  cmp r15,r13
  jne .Lpart
#endif
.Ldone:
  mov rax,r14
  restore
.Lrequest:
  more
  jmp .Lpart

#ifdef LINKS
.globl padded
padded:
  save
  xor r14d,r14d
  xor r15d,r15d
  test r13,r13
  jz .Lreturn
.Lparts:
#ifdef WHOLE
  mov rbx,r13
  mov rsi,r13
#else
  lea rbx,[r15+2048]
  cmp rbx,r13
  cmovg rbx,r13
  mov rsi,rbx
  sub rsi,r15
#endif
  shl rsi,5
  mov rax,[r12]
  lea rcx,[rax+rsi]
  cmp rcx,[r12+8]
  ja .LpadMore
  mov [r12],rcx
.Lpad:
  inc r15
  mov QWORD PTR [rax],2
  mov [rax+8],r15
  mov [rax+16],r14
  mov QWORD PTR [rax+24],7
  mov r14,rax
  add rax,32
  cmp r15,rbx
  jne .Lpad
#ifndef WHOLE
  cmp r15,r13
  jne .Lparts
#endif
.Lreturn:
  mov rax,r14
  restore
.LpadMore:
  more
  jmp .Lparts

.globl check
check:
  test rdi,rdi
  je .Lcount
.Lcheck:
  cmp [rdi+16],rsi
  jne .Lbad
  dec rsi
  mov rdi,[rdi+8]
  test rdi,rdi
  jne .Lcheck
.Lcount:
  mov rax,rsi
  ret
.Lbad:
  mov rax,-1
  ret

.globl sum
sum:
  xor eax,eax
  test rdi,rdi
  jz .Lresult
.Ladd:
  add rax,[rdi+8]
  add rax,[rdi+24]
  mov rdi,[rdi+16]
#else
.globl sum
sum:
  xor eax,eax
  test rdi,rdi
  jz .Lresult
.Ladd:
  add rax,[rdi+8]
  mov rdi,[rdi+16]
#endif
#else
#define WIDTH 824
#define LAST 816
  lea rbx,[rip+.Lfields]

  mov r14,[r12+16]
  mov r15,r14
  mov rax,[r12]
  mov rdx,[r12+8]
  test r13,r13
  jz .Lempty
.Lmake:
  lea rcx,[rax+WIDTH]
  cmp rcx,rdx
  ja .Lextend
  mov QWORD PTR [rax],1
  mov [rax+8],r13
  xor esi,esi
.LfieldsCopy:
  movdqa xmm0,[rbx+rsi]
  movdqa xmm1,[rbx+rsi+16]
  movdqu [rax+rsi+16],xmm0
  movdqu [rax+rsi+32],xmm1
  add esi,32
  cmp esi,800
  jne .LfieldsCopy
  lea rsi,[r13+r13*2]
  mov [rax+472],rsi
  mov QWORD PTR [rax+LAST],0
  mov [r15],rax
  add r15,8
  mov rax,rcx
  dec r13
  jne .Lmake
  mov [r12],rax
  mov [r12+16],r14
  mov rdx,[r12+24]
  xor eax,eax
.Lconnect:
  sub r15,8
  mov rcx,[r15]
  mov [rcx+LAST],rax
  mov rax,rcx
  cmp BYTE PTR [rcx+4],0
  jne .Lrecord
.Lnext:
  cmp r15,r14
  jne .Lconnect
  mov [r12+24],rdx
  restore
.Lrecord:
  mov BYTE PTR [rcx+4],0
  mov [rdx],rcx
  add rdx,8
  jmp .Lnext
.Lextend:
  mov [r12],rax
  mov [r12+16],r15
  mov rdi,r12
  mov esi,WIDTH
  call refill
  mov rax,[r12]
  mov rdx,[r12+8]
  jmp .Lmake
.Lempty:
  xor eax,eax
  restore

.globl sum
sum:
  xor eax,eax
  test rdi,rdi
  jz .Lresult
.Ladd:
  add rax,[rdi+8]
  add rax,[rdi+16]
  add rax,[rdi+472]
  add rax,[rdi+808]
  mov rdi,[rdi+LAST]
#endif
  test rdi,rdi
  jne .Ladd
.Lresult:
  ret
#ifdef WIDE
.section .rodata
.p2align 4
.Lfields:
.set number,0
.rept 100
  .quad number
  .set number,number+1
.endr
#endif
.section .note.GNU-stack,"",@progbits
