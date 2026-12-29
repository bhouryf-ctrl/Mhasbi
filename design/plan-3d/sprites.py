"""Calcule avec Blender (pip install bpy) les chaises, leurs ombres, la plante et le buisson du plan de salle, dans le dossier donné."""
import bpy,sys,json,math as M,random
from mathutils import Vector
K,PH,SC,SP='d',0,1,48
random.seed(4)
bpy.ops.wm.read_factory_settings(use_empty=True)
S=bpy.context.scene;col=S.collection
def hx(h):
    c=[int(h[i:i+2],16)/255 for i in(1,3,5)];return [x/12.92 if x<=.04045 else((x+.055)/1.055)**2.4 for x in c]+[1]
MC={}
def mt(h,rough=.7,noise=0,scale=6,h2=None,metal=0):
    k=(h,rough,noise,h2,metal)
    if k in MC:return MC[k]
    m=bpy.data.materials.new(h);m.use_nodes=True;n=m.node_tree.nodes;b=next(x for x in n if x.type=='BSDF_PRINCIPLED');b.inputs['Base Color'].default_value=hx(h);b.inputs['Roughness'].default_value=rough;b.inputs['Metallic'].default_value=metal
    if h2:
        t=n.new('ShaderNodeTexNoise');t.inputs['Scale'].default_value=scale;t.inputs['Detail'].default_value=8;g=n.new('ShaderNodeTexCoord');r=n.new('ShaderNodeValToRGB');r.color_ramp.elements[0].position=.35;r.color_ramp.elements[1].position=.68;r.color_ramp.elements[0].color=hx(h2);r.color_ramp.elements[1].color=hx(h)
        l=m.node_tree.links;l.new(g.outputs['Object'],t.inputs['Vector']);l.new(t.outputs['Fac'],r.inputs['Fac']);l.new(r.outputs['Color'],b.inputs['Base Color'])
    MC[k]=m;return m
def add(o,m,bev=0,smooth=True):
    o.data.materials.append(m)
    if bev: d=o.modifiers.new('b','BEVEL');d.width=bev;d.segments=4;d.limit_method='ANGLE'
    if smooth and o.type=='MESH':
        for p in o.data.polygons:p.use_smooth=True
        w=o.modifiers.new('n','WEIGHTED_NORMAL') if bev else None
    return o
def box(w,d,h,m,x,y,z,bev=.02,rz=0):
    bpy.ops.mesh.primitive_cube_add(size=1,location=(x,y,z));o=bpy.context.object;o.scale=(w,d,h);bpy.ops.object.transform_apply(location=False,rotation=False,scale=True);o.rotation_euler[2]=rz;return add(o,m,min(bev,w/2.1,d/2.1,h/2.1))
def cyl(r,h,m,x,y,z,bev=.01,r2=None):
    bpy.ops.mesh.primitive_cone_add(vertices=72,radius1=r,radius2=r if r2 is None else r2,depth=h,location=(x,y,z));return add(bpy.context.object,m,bev)
def shape(outer,holes,th,m,bev=.012):
    c=bpy.data.curves.new('s','CURVE');c.dimensions='2D';c.fill_mode='BOTH';c.extrude=th/2;c.bevel_depth=bev
    for P in[outer]+holes:
        s=c.splines.new('POLY');s.points.add(len(P)-1);s.use_cyclic_u=True
        for i,(x,y) in enumerate(P):s.points[i].co=(x,y,0,1)
    o=bpy.data.objects.new('s',c);col.objects.link(o);c.materials.append(m);return o
def arch(x,w,h,y0=.0): 
    r=w/2;return[(x-r,y0),(x+r,y0)]+[(x+r*M.cos(a*M.pi/24),y0+h-r+r*M.sin(a*M.pi/24)) for a in range(25)]
def stand(o,x,y,left=False,z=0): o.rotation_euler=(M.pi/2,0,M.pi/2 if left else 0);o.location=(x,y,z);return o
px,py=(1.78,2.75) if PH and K=='d' else (1.9,3.0) if PH else(2.15,2.5)
RW,RD=px*5+.3,py*3+.2
if K=='c':RW+=.9;RD+=.7
WHITE,LIME=mt('#F4F3EF',.85),mt('#EDEAE3',.7,h2='#E2DED5',scale=9)
OAK=mt('#7C8FB3',.35)
TOP=dict(f='#FBFBF9',s='#2F55B8',b='#FFD53F',p='#FFF0BC',x='#98A5BB');SEAT=dict(s='#3C66CE',b='#F7C22E',p='#FFE08A',x='#8C99B0')
def chair(x,y,rz,on,st,s=1):
    m=mt(SEAT[st],.8) if on or st=='x' else mt('#F6F6F6',.85);leg=mt('#22365C',.4)
    e=bpy.data.objects.new('e',None);col.objects.link(e);L=[]
    o=cyl(.17*s,.075,m,0,0,.36,.03);L.append(o)
    # dossier enveloppant
    v=[];f=[];n=20;r=.185*s
    for i in range(n+1):
        a=M.pi*(.03+.94*i/n);dz=-.02+.29*M.sin(a)**.55
        for rr,z in((r,.33),(r,.40+dz),(r-.045,.40+dz),(r-.045,.33)):v.append((rr*M.cos(a),rr*M.sin(a),z))
    for i in range(n):
        for j in range(4):f.append((4*i+j,4*i+(j+1)%4,4*i+4+(j+1)%4,4*i+4+j))
    f+= [(0,1,2,3),(4*n+3,4*n+2,4*n+1,4*n)]
    me=bpy.data.meshes.new('d');me.from_pydata(v,[],f);me.update();o=bpy.data.objects.new('d',me);col.objects.link(o);add(o,m,.007);bpy.context.view_layer.objects.active=o;L.append(o)
    for a in(.8,2.35,3.93,5.5):L.append(cyl(.013,.34,leg,.13*s*M.cos(a),.13*s*M.sin(a),.17,0))
    for o in L:o.parent=e
    e.location=(x,y,0);e.rotation_euler[2]=rz

def tree(x,y,s=1,z=0,pot=True):
    n0=len(col.objects)
    if pot:cyl(.36*s,.4,WHITE,x,y,.2,.03,.42*s);cyl(.37*s,.02,mt('#5B5348',1),x,y,.405,0)
    z0=.4 if pot else 0
    tr=mt('#8A7B6B',.9);tips=[]
    for a in range(4):
        c=bpy.data.curves.new('t','CURVE');c.dimensions='3D';c.bevel_depth=.035*s;s_=c.splines.new('BEZIER');s_.bezier_points.add(2);an=a*1.6+.3
        P=[(0,0,z0),(.06*M.cos(an+1),.06*M.sin(an+1),z0+.55*s),(.38*s*M.cos(an),.38*s*M.sin(an),z0+(1.0+.12*a)*s)]
        for i,p in enumerate(P):s_.bezier_points[i].co=p;s_.bezier_points[i].radius=1-.35*i;s_.bezier_points[i].handle_left_type=s_.bezier_points[i].handle_right_type='AUTO'
        o=bpy.data.objects.new('t',c);o.location=(x,y,0);col.objects.link(o);c.materials.append(tr);tips.append(P[2])
    v=[];f=[]
    for t in tips+[(0,0,z0+1.25*s)]:
        for i in range(420):
            u=random.uniform(-1,1);a=random.uniform(0,6.283);r=.42*s*random.random()**.4;p=Vector((t[0]+r*M.sqrt(1-u*u)*M.cos(a),t[1]+r*M.sqrt(1-u*u)*M.sin(a),t[2]+r*u*.75))
            d1=Vector((random.gauss(0,1),random.gauss(0,1),random.gauss(0,.6))).normalized();d2=d1.orthogonal().normalized();b=len(v);l=.085*s;q=.02*s
            v+=[p-d1*l,p+d2*q,p+d1*l,p-d2*q];f.append((b,b+1,b+2,b+3))
    me=bpy.data.meshes.new('l');me.from_pydata(v,[],f);o=bpy.data.objects.new('l',me);o.location=(x,y,0);col.objects.link(o);me.materials.append(mt('#7F9C92',.6));me.materials.append(mt('#A9BFB6',.6))
    for i,p in enumerate(me.polygons):p.material_index=i%3==0
    for o in list(col.objects)[n0:]:o.location.z+=z

OUT=sys.argv[1]
PL=mt('#FFFFFF',1)
bpy.ops.mesh.primitive_plane_add(size=9);G=bpy.context.object;G.is_shadow_catcher=True
l=bpy.data.lights.new('s','SUN');l.energy=1.75;l.angle=M.radians(3);o=bpy.data.objects.new('s',l);col.objects.link(o)
el,az=M.radians(52),M.radians(-58);d=Vector((M.sin(az)*M.cos(el),M.cos(az)*M.cos(el),M.sin(el)));o.rotation_euler=d.to_track_quat('Z','Y').to_euler()
w=bpy.data.worlds.new('w');S.world=w;w.use_nodes=True;bg=next(x for x in w.node_tree.nodes if x.type=='BACKGROUND');bg.inputs[0].default_value=(1,1,1,1);bg.inputs[1].default_value=.55
e=M.radians(55);dv=Vector((0,-M.cos(e),M.sin(e)))
c=bpy.data.cameras.new('c');c.type='ORTHO';cam=bpy.data.objects.new('c',c);col.objects.link(cam);cam.rotation_euler=dv.to_track_quat('Z','Y').to_euler();S.camera=cam
S.render.engine='CYCLES';S.cycles.samples=40;S.cycles.use_denoising=True;S.render.film_transparent=True;S.render.image_settings.file_format='PNG';S.render.image_settings.color_mode='RGBA';S.view_settings.view_transform='Standard'
def shot(name,scale,px,z=0,x=0,y=0):
    c.ortho_scale=scale;cam.location=Vector((x,y,z))+dv*20;S.render.resolution_x=S.render.resolution_y=px;S.render.filepath=OUT+'/'+name;bpy.ops.render.render(write_still=True)
base=set(col.objects)
def wipe():
    for o in list(col.objects):
        if o not in base:bpy.data.objects.remove(o)
for i in range(32):
    phi=i*M.pi/16  # vers ou est le dossier, a l'ecran : 0 droite, 90 devant
    chair(0,0,-phi-M.pi/2,False,'f')
    mine=[o for o in col.objects if o not in base]
    G.hide_render=True;shot(f'c{i:02d}.png',.8,160,.28)
    G.hide_render=False
    for o in mine:o.visible_camera=False
    shot(f's{i:02d}.png',1.3,160,0,.22,-.1);wipe()

tree(0,0,1);shot('plant.png',3.4,384,.5,.5,-.3);wipe()
def bush(sd):
    global random
    random.seed(sd);v=[];f=[]
    for i in range(900):
        u=random.uniform(-.2,1);a=random.uniform(0,6.283);r=.34*random.random()**.35;p=Vector((r*M.sqrt(1-u*u)*M.cos(a),r*M.sqrt(1-u*u)*M.sin(a),.08+r*u*1.15))
        d1=Vector((random.gauss(0,1),random.gauss(0,1),random.gauss(0,.7))).normalized();d2=d1.orthogonal().normalized();b=len(v)
        v+=[p-d1*.08,p+d2*.026,p+d1*.08,p-d2*.026];f.append((b,b+1,b+2,b+3))
    me=bpy.data.meshes.new('l');me.from_pydata(v,[],f);o=bpy.data.objects.new('l',me);col.objects.link(o);me.materials.append(mt('#7F9C92',.6));me.materials.append(mt('#A9BFB6',.6))
    for i,p in enumerate(me.polygons):p.material_index=i%3==0
bush(1);shot('bush.png',1.2,160,.15,.1)
