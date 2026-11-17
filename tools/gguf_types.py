import sys, struct, collections
T={0:'F32',1:'F16',2:'Q4_0',3:'Q4_1',6:'Q5_0',7:'Q5_1',8:'Q8_0',9:'Q8_1',10:'Q2_K',
   11:'Q3_K',12:'Q4_K',13:'Q5_K',14:'Q6_K',15:'Q8_K',16:'IQ2_XXS',17:'IQ2_XS',
   18:'IQ3_XXS',19:'IQ1_S',20:'IQ4_NL',21:'IQ3_S',22:'IQ2_S',23:'IQ4_XS',
   24:'I8',25:'I16',26:'I32',27:'I64',28:'F64',29:'IQ1_M',30:'BF16',39:'MXFP4'}
f=open(sys.argv[1],'rb')
assert f.read(4)==b'GGUF'
ver,=struct.unpack('<I',f.read(4)); nt,=struct.unpack('<Q',f.read(8)); nkv,=struct.unpack('<Q',f.read(8))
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
c=collections.Counter(); sizes=collections.Counter()
for _ in range(nt):
    name=rs().decode(); nd,=struct.unpack('<I',f.read(4))
    dims=struct.unpack('<%dQ'%nd,f.read(8*nd)); ty,=struct.unpack('<I',f.read(4)); f.read(8)
    n=1
    for d in dims: n*=d
    c[T.get(ty,ty)]+=1; sizes[T.get(ty,ty)]+=n
tot=sum(sizes.values())
print(f"{sys.argv[1].split('/')[-1]}   텐서 {nt}개")
for k,v in sizes.most_common():
    print(f"  {k:<8} 텐서 {c[k]:>3}개   파라미터 {v/1e6:8.1f}M  ({100*v/tot:5.1f}%)")
