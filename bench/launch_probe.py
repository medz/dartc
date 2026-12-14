import json, shutil
from pathlib import Path
from statistics import median
import subprocess as sp
import tempfile
import re
import sys

compiler = Path(sys.argv[1]).resolve()
out = Path(sys.argv[2])
iterations = [1,500,2000,6000,20000]
if sys.platform != 'linux':
    iterations = [1,500,2000]
source = Path('test/crossing/objects.dart').read_text()
files = dict(re.findall(r'\x60{3}c (\S+)\n(.*?)\n\x60{3}',Path('bench/heap_calls.md').read_text(),re.S))

def result(k):
    s = 0
    for i in range(k):
        w = i % 40
        a = w*w if i%2 else (i%50)*3
        s += a + (w if i%2 else 0) + max(a,2*(i%60)) + max(35,a)
        s += (i-1 if i%100 else -1) + (3 if i%3 else 1) + 2*i+1
    return str(s)+'\n'

with tempfile.TemporaryDirectory() as tmp, out.open('w') as log:
    d = Path(tmp)
    def build(*args):
        sp.run(args,cwd=d,check=True)
    for name,body in files.items():
        (d/name).write_text(body+'\n')
    build('clang','-O2','clock.c','-o','clock')
    ops = []
    if sys.platform=='linux':
        (d/'main.c').write_text('''
#define _GNU_SOURCE
#include <pthread.h>
#include <time.h>
#include <sys/resource.h>
#include <stdio.h>
static long ns(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC,&t);
  return t.tv_sec*1000000000L+t.tv_nsec;
}
int main(void) {
  pthread_attr_t a;
  struct rusage first,last;
  getrusage(RUSAGE_SELF, &first);
  long t0 = ns();
  void *p;
  size_t n;
  if (pthread_getattr_np(pthread_self(), &a)) return 1;
  long t1 = ns();
  if (pthread_attr_getstack(&a, &p, &n) || pthread_attr_destroy(&a)) return 1;
  long t2 = ns();
  getrusage(RUSAGE_SELF, &last);
  printf("%ld %ld %ld\\n",t1-t0,t2-t1,last.ru_minflt-first.ru_minflt);
  return 0;
}
''')
        build('clang','-O2','main.c','-pthread','-o','stack')
    for k in iterations:
        (d/'objects.dart').write_text(source.replace('20000',str(k)))
        build(compiler,d/'objects.dart','--report-backend','-o',d/f'native{k}')
        (d/'caller.c').write_text(files['caller.c'].replace('2000000',str(k))+'\n')
        build('clang','-O2','-g0','-fwrapv','caller.c','kernel.c','-o',f'c{k}')
        for arm in ['native','c','repeat']:
            exe = ('c' if arm=='repeat' else arm)+str(k)
            ops.append((k,arm,exe,result(k)))
    if shutil.which('strace'):
        for arm in ['native','c']:
            for k in [1,20000]:
                exe=d/(arm+str(k))
                path=d/'trace'
                traced=sp.run(['strace','-T','-e','trace=prlimit64,getrlimit,openat,ioctl,mmap,mprotect,munmap,brk','-o',path,exe],capture_output=True,text=True)
                if traced.returncode==0:
                    assert traced.stdout==result(k)
                    for line in path.read_text().splitlines():
                        print('OS calls',k,arm,line)
                else:
                    print('Trace unavailable',traced.stderr[:160])
    timings = {(k,a):[] for k,a,_,_ in ops}
    costs = []
    for i in range(-1,4*len(ops)):
        offset=i%len(ops)
        seq = ops[offset:]+ops[:offset]
        if i//len(seq)%2:
            seq.reverse()
        if sys.platform=='linux':
            t = list(map(int,sp.check_output([d/'stack'],text=True).split()))
            print(json.dumps([i,'stack',*t]),file=log)
            if i>=0: costs.append(t)
        for j,(k,arm,exe,want) in enumerate(seq):
            r = sp.run([d/'clock',d/exe],text=True,check=True,capture_output=True)
            assert r.stdout == want,(k,arm,r.stdout,want)
            sample = list(map(int,r.stderr.split()[1:]))
            print(json.dumps([i,j,k,arm,*sample]),file=log)
            if i>=0: timings[k,arm].append(sample)
    if costs: print('Stack query ns, stack range ns, minor faults',list(map(median,zip(*costs))))
    for (k,a),v in timings.items():
        print('Startup',k,a,*map(median,zip(*v)))
