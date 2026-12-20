#define _GNU_SOURCE
#include <assert.h>
#include <errno.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
extern void *probe_copy(void *,const void *,size_t);
extern void *probe_move(void *,const void *,size_t);
extern void *probe_fill(void *,int,size_t);
extern uint64_t probe_try(void *),probe_exchange(void *,uint64_t),probe_acquire(void *);
extern void *probe_map(void *,size_t,int,int,int,off_t);
extern long probe_release(void *,size_t),probe_write(int,void *,size_t);
static unsigned char *buffer(size_t page) {
  void *b=probe_map(NULL,3*page,PROT_NONE,MAP_PRIVATE|MAP_ANONYMOUS,-1,0);
  assert(b != MAP_FAILED && !mprotect((char *)b+page,page,PROT_READ|PROT_WRITE));
  return (unsigned char *)b+page;
}

static void bytes(size_t page) {
  unsigned char *a=buffer(page),*b=buffer(page),*ref=malloc(page);
  unsigned checked=0;
  assert(ref && probe_map(NULL,0,PROT_NONE,MAP_PRIVATE|MAP_ANONYMOUS,-1,0)==MAP_FAILED);
  assert(probe_write(-1, a, 1)==-EBADF);
  for (size_t j=0;j<page;j++) a[j]=(unsigned char)(j*41+13);
  for (size_t n=0;n<=1025;n++) {
    const int patterns[]={-1000,-1,0,1,42,255,256,1025};
    for(unsigned i=0;i<sizeof(patterns)/sizeof(*patterns);i++) {
      const int c=patterns[i];
      const size_t at=(i & 1)?page-n:0;
      memset(b,0x55,page); memset(ref,0x55,page);
      assert(probe_fill(b+at,c,n)==b+at);
      memset(ref+at,c,n);
      assert(!memcmp(b,ref,page)); checked++;
      const size_t src=(i & 2)?page-n:0;
      assert(probe_copy(b+at,a+src,n)==b+at);
      memcpy(ref+at,a+src,n);
      assert(!memcmp(b,ref,page)); checked++;
    }
    for (int shift=-33;shift<=33;shift++) {
      for(int top=0;top<2;top++) {
        size_t p=top?page-n-abs(shift):0;
        size_t src=p+(shift<0?-shift:0), dest=p+(shift>0?shift:0);
        memcpy(b,a,page); memcpy(ref,a,page);
        assert(probe_move(b+dest,b+src,n)==b+dest);
#ifdef __x86_64__
        unsigned long flags; asm volatile("pushfq;popq %0":"=r"(flags));
        assert(!(flags & 0x400));
#endif
        memmove(ref+dest,ref+src,n); assert(!memcmp(b,ref,page)); checked++;
      }
    }
  }
  free(ref);
  assert(!probe_release(a-page,page*3) && !probe_release(b-page,page*3));
  printf("guarded intervals %u, page %zu\n",checked,page);
}

struct { uint32_t before, lock, after; } g={0x23456789,0,0xfedcba98};
static uint64_t count;
static void *owner(void *unused) {
  for(unsigned i=0;i<50000;i++){
    while(probe_try(&g.lock)){}
    ++count;
    assert(probe_exchange(&g.lock,0)==1);
  }
  return unused;
}
static void atomic_gate(void) {
  uint32_t states[]={0,1,2,3,0xffffffff,0x80000000,0x110ab35};
  for(size_t i=0;i<sizeof(states)/sizeof(*states);i++){
    uint32_t v=states[i];
    assert(probe_exchange(&g.lock,v)==0);
    assert(probe_acquire(&g.lock)==v);
    assert(probe_try(&g.lock)==v);
    assert(probe_exchange(&g.lock,0)==(v?v:1));
    assert(g.before==0x23456789 && g.after==0xfedcba98);
  }
  pthread_t t[4];
  for(unsigned i=0;i<4;i++) assert(!pthread_create(t+i,NULL,owner,NULL));
  for(unsigned i=0;i<4;i++) assert(!pthread_join(t[i],NULL));
  assert(count==200000 && !g.lock);
  printf("critical updates %lu\n",(unsigned long)count);
}

int main(void) {
  bytes((size_t)sysconf(_SC_PAGESIZE)); atomic_gate();
}
