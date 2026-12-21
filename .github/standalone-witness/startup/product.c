#include <stdint.h>
#include <sys/mman.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
extern int original_parse(const unsigned char*,uint64_t*);
extern int trial_parse(const unsigned char*,uint64_t*);
static uint64_t tests;
static unsigned char *guard;
static void run(const char *string) {
  const size_t length=strlen(string);
  unsigned char *s=guard-length-1;
  memcpy(s,string,length+1);
  unsigned char *p=s;
  int negative=*p=='-';
  p+=negative||*p=='+';
  int base=10;
  if (*p=='0' && (p[1]=='x'||p[1]=='X')) { base=16; p+=2; }
  unsigned __int128 magnitude=0;
  int ok=*p!=0;
  while(*p && ok) {
    unsigned ch=*p++;
    unsigned d=ch>='0'&&ch<='9'?ch-'0':
      ch>='a'&&ch<='f'?ch-'a'+10:
      ch>='A'&&ch<='F'?ch-'A'+10:99;
    magnitude=magnitude*base+d;
    ok=d<base && magnitude<=(base==16?UINT64_MAX:(uint64_t)INT64_MAX+negative);
  }
  const uint64_t canary=UINT64_C(0x6b8b4567327b23c6);
  uint64_t a=canary,b=canary;
  uint64_t expected=ok?(negative?0-magnitude:magnitude):canary;
  int before=original_parse(s,&a), after=trial_parse(s,&b);
  if (before!=ok || after!=ok || a!=expected || b!=expected || memcmp(s,string,length+1)!=0) {
    fprintf(stderr,"Mismatch %d/%d/%d %llu %llu %llu\n",before,after,ok,(unsigned long long)a,(unsigned long long)b,(unsigned long long)expected);
    exit(1);
  }
  ++tests;
}
#define ENDPOINT(name) \
    extern uint64_t original_##name(uint64_t, uint64_t, uint64_t); \
    extern uint64_t trial_##name(uint64_t, uint64_t, uint64_t)
ENDPOINT(left);
ENDPOINT(right);
ENDPOINT(sub);
ENDPOINT(low);
ENDPOINT(alias);
ENDPOINT(live);

static void words(void) {
  uint64_t calls = 0;
  const uint64_t inputs[] = {
    0,1,2,3,7,10,15,16,31,32,63,64,255,257,65535,65536,0x5555555555555555,
    0xaaaaaaaaaaaaaaaa,UINT32_MAX,UINT64_C(1)<<32,INT64_MAX,UINT64_C(1)<<63,
    UINT64_MAX-1,UINT64_MAX,
  };
  const size_t n=sizeof(inputs)/sizeof(inputs[0]);
#define CHECK(name,value) do { \
  if(original_##name(x,y,z)!=(value) || trial_##name(x,y,z)!=(value)) { \
    fprintf(stderr,"wrong " #name " at %zu %zu %zu\n",i,j,k); \
    exit(3); \
  } \
  ++calls; \
} while(0)
  for(size_t i=0;i<n;i++) for(size_t j=0;j<n;j++) for(size_t k=0;k<n;k++) {
    const uint64_t x=inputs[i],y=inputs[j],z=inputs[k],p=x*y;
    CHECK(left,p+z);
    CHECK(right,z+p);
    CHECK(sub,z-p);
    CHECK(low,(z+p)&UINT32_MAX);
    CHECK(alias,p+x);
    CHECK(live,z+p+p);
  }
  printf("word checks=%llu\n",(unsigned long long)calls);
}

int main(void) {
  words();
  long page=sysconf(_SC_PAGESIZE);
  guard=mmap(0,page*2,PROT_READ|PROT_WRITE,MAP_PRIVATE|MAP_ANONYMOUS,-1,0);
  if (guard==MAP_FAILED) return 2;
  guard+=page;
  if(mprotect(guard,page,PROT_NONE)) return 2;
  const char *prefix[]={
    "","+","-","00","-0","0x","+0X","-0x","0x0000","00x",
    "922337203685477580","+922337203685477580","-922337203685477580",
    "922337203685477581","-922337203685477581","1152921504606846975","1152921504606846976",
    "1844674407370955161","0xfffffffffffffff","0x1000000000000000","-0Xffffffffffffffff",
  };
  char input[4096];
  for (size_t i=0;i<sizeof(prefix)/sizeof(*prefix);i++) {
    strcpy(input,prefix[i]);
    int n=strlen(input);
    run(input);
    for(int a=1;a<256;a++) {
      input[n]=a;
      input[n+2]=0;
      for(int b=0;b<256;b++){
        input[n+1]=b;
        run(input);
      }
    }
  }
  for(int v=0;v<16;v++){
    memset(input,'0',sizeof(input)-1);
    input[sizeof(input)-2]="0123456789ABCDEF"[v];
    input[sizeof(input)-1]=0;
    run(input);
    input[1]='x';
    run(input);
  }
  printf("guarded inputs=%llu page=%ld\n",(unsigned long long)tests,page);
}
