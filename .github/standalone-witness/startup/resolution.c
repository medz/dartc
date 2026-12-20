#include <limits.h>
#include <stdio.h>
#include <stdint.h>
#include <time.h>

static uint64_t stamp(clockid_t clock) {
  struct timespec t;
  if (clock_gettime(clock, &t)) return 0;
  return t.tv_sec * 1000000000ULL + t.tv_nsec;
}
static void check(clockid_t clock, const char *label) {
 struct timespec r;
 if (clock_getres(clock,&r)) return;
 uint64_t before=stamp(clock), best=UINT64_MAX, same=0;
 for (int i=0; i<100000; i++){
   uint64_t next=stamp(clock);
   if(next==before) same++;
   else if(next-before<best) best=next-before;
   before=next;
 }
 printf("%s resolution_ns=%ld observed_min_nonzero_ns=%llu tied=%llu/100000\n",label,r.tv_nsec,best,same);
}
int main(void){
 check(CLOCK_MONOTONIC,"monotonic");
 check(CLOCK_MONOTONIC_RAW,"raw");
}
