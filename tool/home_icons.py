"""Draws the home icons: one isometric family, one stroke, three shades of one colour.

python tool/home_icons.py    writes lib/widgets/home_icon_parts.dart

Each part belongs to a group, and lib/widgets/home_icon.dart moves the groups.
"""
import math

C, S = math.cos(math.radians(30)), 0.5
ICONS = {}


class Icon:
    def __init__(s,cx=32,cy=32): s.cx,s.cy,s.e,s.g,s.o=cx,cy,[],'',(32,32)
    def group(s,name,x=32,y=32): s.g,s.o=name,(x,y); return s
    def add(s,kind,d,shade=0,w=0): s.e.append((s.g,kind,shade,w,s.o,d))
    def p(s,x,y,z): return (s.cx+(x-y)*C, s.cy+(x+y)*S-z)
    def raw(s,d,fill=None,w=2.2): s.add('line' if fill is None else 'face',d,fill or 0,w)
    def path(s,pts,close=True): return 'M'+'L'.join(f'{x:.2f} {y:.2f}' for x,y in pts)+('Z' if close else '')
    def poly(s,pts3,fill=None,close=True,w=2.2): s.raw(s.path([s.p(*q) for q in pts3],close),fill,w)
    def line(s,pts3,w=2.0): s.poly(pts3,None,False,w)
    def box(s,x,y,z,a,b,c,t=(.08,.2,.36)):
        X,Y,Z=x+a,y+b,z+c
        s.poly([(x,y,Z),(X,y,Z),(X,Y,Z),(x,Y,Z)],t[0])
        s.poly([(x,Y,z),(X,Y,z),(X,Y,Z),(x,Y,Z)],t[1])
        s.poly([(X,y,z),(X,Y,z),(X,Y,Z),(X,y,Z)],t[2])
    def coin(s,x,y,r=10,h=4.5,top=.08,side=.36):
        k=r*.577
        s.raw(f'M{x-r} {y}v{h}a{r} {k:.2f} 0 0 0 {2*r} 0v{-h}',side)
        s.raw(f'M{x-r} {y}a{r} {k:.2f} 0 1 0 {2*r} 0a{r} {k:.2f} 0 1 0 {-2*r} 0Z',top)
    def person(s,x,y,k=1,f=(.1,.3)):
        r=6.2*k
        s.raw(f'M{x-r:.2f} {y:.2f}a{r:.2f} {r:.2f} 0 1 0 {2*r:.2f} 0a{r:.2f} {r:.2f} 0 1 0 {-2*r:.2f} 0Z',f[0])
        w,t=11*k,y+10*k
        s.raw(f'M{x-w:.2f} {t+12*k:.2f}v{-2.5*k:.2f}a{w:.2f} {9*k:.2f} 0 0 1 {2*w:.2f} 0v{2.5*k:.2f}a{w:.2f} {5.2*k:.2f} 0 0 1 {-2*w:.2f} 0Z',f[1])
    def badge(s,x,y,kind):
        d={'plus':f'M{x-4} {y}h8M{x} {y-4}v8','check':f'M{x-4} {y+.3}l2.9 3 5.2-6','up':f'M{x} {y+4}v-8M{x-3.4} {y-.8}L{x} {y-4.2}l3.4 3.4','down':f'M{x} {y-4}v8M{x-3.4} {y+.8}L{x} {y+4.2}l3.4-3.4','clock':f'M{x} {y-4.4}V{y}l3.2 2'}[kind]
        s.group('badge',x,y)
        for kind_,r in(('gap',11),('solid',8.6)): s.add(kind_,f'M{x-r} {y}a{r} {r} 0 1 0 {2*r} 0a{r} {r} 0 1 0 {-2*r} 0Z')
        s.group('mark',x,y).add('mark',d,0,2.3)
    def save(s,name): ICONS[name]=s.e

def doc(i,x=-13,y=-2,z=-14,w=27,h=30,lines=3):
    t=4; i.box(x,y,z,w,t,h,(.3,.08,.36)); Y=y+t
    for n in range(lines):
        i.group(f'line{n}'); zz=z+h-7-n*6; i.line([(x+5,Y,zz),(x+w-(5 if n<lines-1 else 10),Y,zz)])
# basket
i=Icon(32,37)
i.poly([(-14,-9,3),(14,-9,3),(14,9,3),(-14,9,3)],.06)
i.line([(-6,-9,3),(-6,-9,16),(-6,9,16),(-6,9,3)]); i.group('item').box(-2,-5,-4,10,10,12); i.group('');
i.poly([(-14,9,3),(14,9,3),(11,7,-12),(-11,7,-12)],.2); i.poly([(14,-9,3),(14,9,3),(11,7,-12),(11,-7,-12)],.36)
for k in(-6,1,8): i.line([(k,9,-1),(k*.85,7.6,-8)])
for k in(-3,3): i.line([(14,k,-1),(11.9,k*.85,-8)])
i.save('order')
# invoice
i=Icon(29,33); doc(i); i.badge(49,46,'plus'); i.save('invoice')
# collect: coins with money coming in
i=Icon();
for n in range(3): i.group(f'stack{n}').coin(25,46-n*7,13,5)
i.badge(47,20,'down'); i.save('collect')
# customers
i=Icon(); i.group('two').person(42,18,.92,(.08,.2)); i.group('one').person(22,26,1.08); i.save('customers')
# dues
i=Icon(29,33); doc(i); i.badge(49,46,'clock'); i.save('dues')
# visit: pin on a tile
i=Icon(32,46); i.box(-13,-13,-5,26,26,4)
i.group('pin'); i.raw('M32 46C26 37 20 31 20 21.500a12 12 0 0 1 24 0C44 31 38 37 32 46Z',.3); i.raw('M27.500 21.500a4.500 4.500 0 1 0 9 0a4.500 4.500 0 1 0-9 0Z',.0); i.save('visit')
# orders: megaphone
i=Icon(); i.group('horn',18,36); i.raw('M12 27L40 12V44L12 37Z',.2); i.raw('M40 12a5.500 16 0 0 1 0 32a5.500 16 0 0 1 0-32Z',.08); i.raw('M12 27a3 5 0 0 0 0 10',.36); i.raw('M18 38.600L21.500 52.500h7L25.500 40.400',.36)
i.group('waves').raw('M51 20l5-3M53 28.500h6M51 37l5 3'); i.save('orders')
# notes: a pad
i=Icon(32,34); i.box(-12,-15,-6,24,30,7)
for k,(n,e) in enumerate([(-8,7),(-2,7),(4,1)]): i.group(f'line{k}').line([(-7,n,1),(e,n,1)])
i.group('pen')
i.raw('M44 31L55 12.500l5 3L49 34l-5.800 3Z',.3); i.save('notes')
# new customer
i=Icon(); i.group('one').person(27,21,1.25); i.badge(49,45,'plus'); i.save('new-customer')
# material request
i=Icon(29,36); i.group('box'); i.box(-13,-13,-11,26,26,24); i.poly([(-4,-13,13),(4,-13,13),(4,13,13),(-4,13,13)],.3); i.poly([(-4,13,13),(4,13,13),(4,13,5),(-4,13,5)],.3); i.badge(50,49,'down'); i.save('material')
# van
i=Icon(33,35); i.group('wind'); i.raw('M2 21.500l-9-5.200M0 30l-12-6.900M4 38l-8-4.600'); i.group('van'); i.box(-22,-8,-9,27,16,21)
i.poly([(5,-8,7),(11,-8,7),(11,8,7),(5,8,7)],.08); i.poly([(11,-8,7),(11,8,7),(17,8,0),(17,-8,0)],.14); i.poly([(5,8,-9),(17,8,-9),(17,8,0),(11,8,7),(5,8,7)],.2); i.poly([(17,-8,-9),(17,8,-9),(17,8,0),(17,-8,0)],.36)
for x in(-14,10):
    a,b=i.p(x,8.5,-9); i.add('solid',f'M{a-3.8:.2f} {b+1.2:.2f}a4 5 -18 1 0 7.600 -2.400a4 5 -18 1 0 -7.600 2.400Z')
i.save('vehicles')
# expense: wallet with money going out
i=Icon(29,36); i.box(-17,-5,-12,30,10,23); i.poly([(3,5,-4),(13,5,-4),(13,5,4),(3,5,4)],.36); i.line([(-13,0,11),(-13,0,11)]); i.badge(50,46,'up'); i.save('expense')
# my expenses: a ledger pile
i=Icon(32,40)
for n,(a,b) in enumerate([(0,0),(2,-1),(-1,1)]): i.group(f'stack{n}').box(-15+a,-11+b,-9+n*8,28,22,6.5)
i.line([(-8,-4,13.500),(6,-4,13.500)]); i.line([(-8,2,13.500),(1,2,13.500)]); i.save('my-expenses')
# treasury: a safe
i=Icon(32,34); i.box(-14,-12,-15,28,24,29)
i.poly([(-9.500,12,-10.500),(9.500,12,-10.500),(9.500,12,9.500),(-9.500,12,9.500)],.1)
a,b=i.p(0,12,-.5); i.raw(f'M{a-5.2:.2f} {b-3:.2f}a5.200 6.200 -30 1 0 10.400 6a5.200 6.200 -30 1 0-10.400-6Z',.1); i.group('dial',round(a,2),round(b,2)).raw(f'M{a:.2f} {b-4.5:.2f}V{b+4.5:.2f}M{a-4:.2f} {b-2:.2f}L{a+4:.2f} {b+2:.2f}',None,2); i.save('treasury')
# approvals
i=Icon(29,33); doc(i); i.badge(49,46,'check'); i.save('approvals')
# stock movement: a box between two ways
i=Icon(32,33); i.box(-9,-9,-9,18,18,18)
i.group('around'); i.raw('M9 23C12 14 20 8.500 29 7.800M9 23l-2.600-6.500M9 23l6.300-3'); i.raw('M55 42C52 51 44 56.500 35 57.200M55 42l2.600 6.500M55 42l-6.300 3'); i.save('movement')
# stock balance: stacked boxes
i=Icon(32,39); i.group('stack0').box(-14,-14,-9,13,28,12); i.group('stack1').box(0,-14,-9,14,28,12); i.group('stack2').box(-8,-8,3,16,16,13); i.save('balance')
# team
i=Icon(); i.group('two').person(13.500,26,.72,(.08,.2)); i.group('three').person(50.500,26,.72,(.08,.2)); i.group('one').person(32,23,1.12); i.save('team')
# team treasuries: two safes' worth of notes
i=Icon(32,40)
def notes(x,y,z):
    i.box(x,y,z,15,26,5.500); i.poly([(x,y+10,z+5.500),(x+15,y+10,z+5.500),(x+15,y+17,z+5.500),(x,y+17,z+5.500)],.36); i.poly([(x+15,y+10,z),(x+15,y+17,z),(x+15,y+17,z+5.500),(x+15,y+10,z+5.500)],.36)
i.group('stack0'); notes(-16,-14,-9); i.group('stack1'); notes(1,-14,-9); i.group('stack2'); notes(-8,-14,-2.500); i.save('team-treasuries')


out=["// Written by tool/home_icons.py; change that and run it again.","","enum PartKind { face, line, solid, mark, gap }","",
"class IconPart {","  const IconPart(this.group, this.kind, this.shade, this.width, this.x, this.y, this.path);","",
"  final String group;","  final PartKind kind;","  final double shade, width;","","  /// What the group turns around.","  final double x, y;","",
"  /// On a 64 by 64 board, as in SVG.","  final String path;","}","","const homeIconParts = <String, List<IconPart>>{"]
for name,parts in ICONS.items():
    out.append(f"  '{name}': [")
    out+=[f"    IconPart('{g}', PartKind.{k}, {sh}, {w}, {o[0]}, {o[1]}, '{d}')," for g,k,sh,w,o,d in parts]
    out.append("  ],")
out.append("};")
open('lib/widgets/home_icon_parts.dart','w',encoding='utf-8',newline='\n').write('\n'.join(out)+'\n')
