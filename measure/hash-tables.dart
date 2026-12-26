import 'dart:collection';
var seed=1; int rnd(int n){ seed=(seed*1103515245+12345)&0x7fffffff; return (seed>>8)%n; }
class C{ final int v; C(this.v); bool operator==(Object o)=>o is C&&o.v==v || o is int && o==v; int get hashCode=>v; String toString()=>'C$v'; }
class Bad{ final int v; Bad(this.v); int get hashCode=>3; bool operator==(Object o)=>o is Bad&&o.v==v; String toString()=>'B$v'; }
final pool=<Object?>[null,for(var i=0;i<12;i++) i,for(var i=0;i<12;i++) i+0.0,for(var i=0;i<6;i++) '$i',for(var i=0;i<6;i++) C(i),for(var i=0;i<8;i++) Bad(i),double.nan,-0.0,1<<62,4611686018427387904.0,true,false,(1,2),(1.0,2),(1,2.0),0.5];
Object? key()=>pool[rnd(pool.length)];
void run(String name,Map<Object?,int> m,bool Function(Object?) ok,[bool typed=true]){
  final out=StringBuffer(); final other=<Object?,int>{};
  for(var i=0;i<3000;i++){ final k=key(); 
    try{ switch(rnd(11)){
      case 0||1||2: if(ok(k)) {m[k]=i; } 
      case 3: out.write(m.remove(k)); case 4: out.write(m[k]); case 5: out.write(m.containsKey(k)); case 6: if(ok(k)) out.write(m.putIfAbsent(k,()=>i));
      case 7: out.write(m.keys.contains(k)); case 8: if(ok(k)) out.write(m.update(k,(v)=>v+1,ifAbsent:()=>-i));
      case 9: if(rnd(20)==0) m.removeWhere((k,v)=>v.isEven); case 10: if(rnd(60)==0) m.clear(); else if(rnd(9)==0) out.write(m.length);
    } }catch(e){ out.write(e.runtimeType); } }
  var h=0; for(final c in out.toString().codeUnits) h=(h*31+c)&0xffffffff; print('$name $h ${out.length} ${m.length} $m');
}
void runS(String name,Set<Object?> m,bool Function(Object?) ok){
  final out=StringBuffer();
  for(var i=0;i<3000;i++){ final k=key();
    try{ switch(rnd(9)){ case 0||1||2: if(ok(k)) out.write(m.add(k)); case 3: out.write(m.remove(k)); case 4: out.write(m.contains(k)); case 5: out.write(m.lookup(k)); case 6: if(rnd(30)==0) m.removeAll([key(),key()]); case 7: if(rnd(50)==0) out.write(m.union({key()}.where(ok).toSet()).length); case 8: if(rnd(50)==0) m.retainAll([for(var j=0;j<30;j++) key()]); } }catch(e){ out.write(e.runtimeType); } }
  var h=0; for(final c in out.toString().codeUnits) h=(h*31+c)&0xffffffff; print('$name $h ${out.length} ${m.length} $m');
}
const cm={1:1,25:2,'a':3,null:4,true:5}; const cs={1,2,3,4,5,6}; const ci=<int,String>{1:'a',2:'b'};
class M{ static Map? t; int v; M(this.v); int get hashCode=>v; bool operator==(Object o){ t?.remove('z'); return o is M&&o.v==v; } }
void main(){
  run('obj',{},(k)=>true); run('obj2',HashMap(),(k)=>true);
  for(final seed0 in [5,99,1234]){ seed=seed0;
  run('int',<int,int>{}.cast<Object?,int>(),(k)=>k is int); run('intH',HashMap<int,int>().cast<Object?,int>(),(k)=>k is int);
  run('num',<num?,int>{}.cast<Object?,int>(),(k)=>k is num?); run('str',<String,int>{}.cast<Object?,int>(),(k)=>k is String);
  run('C',<C,int>{}.cast<Object?,int>(),(k)=>k is C); run('Bad',<Bad,int>{}.cast<Object?,int>(),(k)=>k is Bad);
  run('idC',Map<C,int>.identity().cast<Object?,int>(),(k)=>k is C); run('idInt',Map<int,int>.identity().cast<Object?,int>(),(k)=>k is int); run('idS',LinkedHashMap<Bad?,int>.identity().cast<Object?,int>(),(k)=>k is Bad?);
  run('cus',LinkedHashMap<int,int>(equals:(a,b)=>a%5==b%5,hashCode:(k)=>k%5).cast<Object?,int>(),(k)=>k is int);
  run('cusN',LinkedHashMap<num,int>(equals:(a,b)=>a==b).cast<Object?,int>(),(k)=>k is num);
  run('cusV',LinkedHashMap<num,int>(isValidKey:(k)=>k is num).cast<Object?,int>(),(k)=>k is num);
  runS('sobj',{},(k)=>true); runS('sint',<int>{}.cast<Object?>(),(k)=>k is int); runS('sid',Set<Bad>.identity().cast<Object?>(),(k)=>k is Bad); runS('scus',LinkedHashSet<String>(equals:(a,b)=>a.length==b.length,hashCode:(s)=>s.length).cast<Object?>(),(k)=>k is String); }
  print([for(final k in pool) cm[k]]); print([for(final k in pool) cs.contains(k)]); print([for(final k in pool) (cs as Set).lookup(k)]); print([for(final k in pool) (ci as Map)[k]]); print([for(final k in pool) const <int>{}.contains(k)]);print([for(final k in pool) Map.unmodifiable({1:2,0.5:3})[k]]);
  final u=Set<num>.unmodifiable([1,2.5,3]); print([for(final k in pool) u.contains(k)]);
  final mm=<Object?,int>{'z':1,M(1):2,M(2):3}; M.t=mm; try{ print(mm[M(1)]); }on ConcurrentModificationError{print('cme');} M.t=null; print(mm.length);
  final big=<int,int>{for(var i=0;i<5000;i++) i*65536:i}; final copy=Map.of(big); copy.remove(65536.0); big[65536.0.toInt()]=9; print('${big.length} ${copy.length} ${big[131072.0]} ${copy[65536]}');
}
