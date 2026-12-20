.text
.globl map_region,unmap_region
#ifdef __aarch64__
map_region:
  mov x8,#222
  svc #0
  ret
unmap_region:
  mov x8,#215
  svc #0
  ret
#else
map_region:
  movq %rcx,%r10
  movl $9,%eax
  syscall
  ret
unmap_region:
  movl $11,%eax
  syscall
  ret
#endif
.section .note.GNU-stack,"",%progbits
