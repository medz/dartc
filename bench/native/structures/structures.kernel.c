#include "structures.h"

#ifndef WIDE
Node *build(Arena *a, int64_t n) {
  Node *next = NULL;
  for (int64_t k=0;k<n;) {
#ifdef WHOLE
    int64_t end = n;
    Node *p = reserve(a,n*sizeof(Node));
#else
    int64_t end = k+65536/sizeof(Node);
    if (end > n) end = n;
    size_t bytes = (end-k)*sizeof(Node);
    if ((size_t)(a->limit-a->cursor) < bytes) {
      *a->roots++ = next;
      refill(a,bytes);
      --a->roots;
    }
    Node *p = (Node *)a->cursor;
    a->cursor += bytes;
#endif
    do {
      *p = (Node){.h.tag=NODE,.next=next,.value=++k};
      next = p++;
    } while (k!=end);
  }
  return next;
}
#ifdef LINKS
int64_t check(Node *p,int64_t n) {
  while (p) {
    if (p->value != n) return -1;
    --n;
    p = p->next;
  }
  return n;
}
Padded *padded(Arena *a, int64_t n) {
  Padded *next = NULL;
  for (int64_t k=0;k<n;) {
#ifdef WHOLE
    int64_t end = n;
    Padded *p = reserve(a,n*sizeof(Padded));
#else
    int64_t end = k+65536/sizeof(Padded);
    if (end > n) end = n;
    size_t bytes = (end-k)*sizeof(Padded);
    if ((size_t)(a->limit-a->cursor) < bytes) {
      *a->roots++ = next;
      refill(a,bytes);
      --a->roots;
    }
    Padded *p = (Padded *)a->cursor;
    a->cursor += bytes;
#endif
    do {
      *p = (Padded){.h.tag=PADDED,.value=++k,.next=next,.extra=7};
      next = p++;
    } while (k!=end);
  }
  return next;
}
int64_t sum(Padded *p) {
  int64_t value = 0;
  for (;p;p=p->next) value+=p->value+p->extra;
  return value;
}
#endif
#else
Node *build(Arena *a, int64_t n) {
  void **start = a->roots;
  for (;n>0;--n) {
    Node *p = reserve(a,sizeof(Node));
    p->h = (Header){NODE};
    p->value = n;
    for (int j=0;j<100;j++) p->field[j]=j;
    p->field[57]=3*n;
    p->next = NULL;
    *a->roots++ = p;
  }
  Node *next = NULL;
  while (a->roots!=start) {
    Node *p = *--a->roots;
    p->next = next;
    remember(a,&p->h);
    next = p;
  }
  return next;
}
#endif
#ifndef LINKS
int64_t sum(Node *p) {
  int64_t value = 0;
  for (;p;p=p->next) {
    value+=p->value;
#ifdef WIDE
    value+=p->field[0]+p->field[57]+p->field[99];
#endif
  }
  return value;
}
#endif
