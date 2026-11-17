import sys, struct, collections
T={0:'F32',1:'F16',2:'Q4_0',3:'Q4_1',6:'Q5_0',7:'Q5_1',8:'Q8_0',10:'Q2_K',11:'Q3_K',
   12:'Q4_K',13:'Q5_K',14:'Q6_K',20:'IQ4_NL',23:'IQ4_XS',30:'BF16'}
f=open(sys.argv[1],'rb'); f.read(4)
struct.unpack('<I',f.read(4)); nt,=struct.unpack('<Q',f.read(8)); nkv,=struct.unpack('<Q',f.read(8))
def rs():
    n,=struct.unpack('<Q',f.read(8)); return f.read(n)
SZ={0:1,1:1,2:2,3:2,4:4,5:4,6:4,7:1,10:8,11:8,12:8}
def skipval(t):
    if t==8: rs()
    elif t==9:
        et,=struct.unpack('<I',f.read(4)); n,=struct.unpack('<Q',f.read(8))
        for _ in range(n): skipval(et)
    else: f.read(SZ[t])
for _ in range(nkv):
    rs(); t,=struct.unpack('<I',f.read(4)); skipval(t)
seen=collections.defaultdict(set)
for _ in range(nt):
    name=rs().decode(); nd,=struct.unpack('<I',f.read(4))
    dims=struct.unpack('<%dQ'%nd,f.read(8*nd)); ty,=struct.unpack('<I',f.read(4)); f.read(8)
    seen[T.get(ty,ty)].add(dims[0])   # 첫 차원 = 행 길이 (양자화 단위)
print(f"{sys.argv[1].split('/')[-1]}")
for t, ds in sorted(seen.items()):
    ds=sorted(ds)
    mark=['%d(%s256)'%(d, '/' if d%256==0 else 'X') for d in ds]
    print(f"  {t:<8} 행길이: {', '.join(mark)}")
