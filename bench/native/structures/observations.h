typedef struct { Header h; int64_t value; } Square;
static Header *shape(Arena *h, int square, int64_t w, int64_t b) {
  if (square) {
    Square *p = reserve(h,sizeof(Square));
    *p = (Square){{SQUARE},w};
    return &p->h;
  }
  Pair *p = reserve(h,sizeof(Pair));
  *p = (Pair){{RECT},w,b};
  return &p->h;
}
static int64_t area(Header *s) {
  if (s->tag == SQUARE) {
    int64_t side = ((Square *)s)->value;
    return side*side;
  }
  Pair *r = (Pair *)s;
  return r->a*r->b;
}
static int64_t areas(Arena *h, Header *p, int n) {
  int64_t total = 0;
  for (int i=0;i<n;++i) {
    total += area(p);
    if (p->tag == SQUARE) p = shape(h,1,((Square *)p)->value+1,0);
    else {
      Pair *r = (Pair *)p;
      p = shape(h,0,r->a+1,r->b+1);
    }
  }
  return total+area(p);
}
static Pair *point(Arena *h, int64_t v) {
  Pair *p = reserve(h,sizeof(Pair));
  *p = (Pair){{POINT},v,v};
  return p;
}
static Holder *holder(Arena *h, int kind, void *target) {
  Holder *p = reserve(h,sizeof(Holder));
  *p = (Holder){{kind},target};
  return p;
}
static void attach(Arena *h, Holder *p, Node *item) {
  p->target = item;
  remember(h,&p->h);
}
static int64_t kinds(Arena *h, int n) {
  Holder *first = holder(h,FIRST,NULL);
  *h->roots++ = first;
  Holder *second = holder(h,SECOND,NULL);
  *h->roots++ = second;
  attach(h,first,build(h,n));
  attach(h,second,build(h,n));
  h->roots -= 2;
  Holder *a=n<0?second:first, *b=n<0?first:second;
  return (a->h.tag==FIRST?10:20)+(b->h.tag==FIRST?1:2)
         + sum(first->target)+sum(second->target);
}
static int64_t extra(Arena *h, int n) {
  int64_t value = point(h,n)->b;
  Node *held = build(h,2);
  *h->roots++ = held;
  value += held==build(h,1);
  --h->roots;
  Header *s = shape(h,n<5,n,1);
  *h->roots++ = s;
  Holder *f = holder(h,CLOSURE,s);
  h->roots[-1] = f;
  value += sum(build(h,3));
  value += area(f->target);
  --h->roots;
  if (n>=150) return value+sum(build(h,4));
  value += sum(build(h,3));
  if (n<100) value += sum(build(h,1));
  return value;
}
static int64_t repeat(Arena *h, int n) {
  Node *kept = build(h,100);
  *h->roots++ = kept;
  int64_t value = 0;
  if (n) {
    value = sum(build(h,50));
    value += areas(h,shape(h,n<20,n,2),10);
    value += extra(h,n);
    value += repeat(h,n-1);
    for (int i=10;i>0;i--) value += point(h,i+3)->a;
  }
  --h->roots;
  return value + sum(kept);
}
