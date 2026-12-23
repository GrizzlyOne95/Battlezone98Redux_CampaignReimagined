"""Build a separate POV-aligned Red Devil cockpit; its panels are the modelled Black Dog kit."""
import sys as _sys; from pathlib import Path as _Path
_sys.path.insert(0, str(_Path(__file__).resolve().parent))
from pathlib import Path
import hashlib,json,sys
sys.path.insert(0,str(Path(__file__).resolve().parent.parent))
import reddevilcockpit as cockpit
ROOT=Path(__file__).resolve().parents[2];REF=ROOT/'References/RedDevilLegacy'

def build():
    parts,skel,world,eye,shell,meta=cockpit.geometry(REF/'original/bvrdev.mesh',REF/'original/bvrdev.skeleton')
    model,glass=cockpit.mesh_bytes(parts,skel,world,eye,shell)
    outputs={};sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
    target=ROOT/'Assets/Models/bvrdev_cockpit.mesh';assert not target.exists() or (REF/'cockpit-build.json').exists(),'refuse unrelated cockpit resource';target.write_bytes(model);outputs[target.relative_to(ROOT).as_posix()]=sha(target)
    target=ROOT/'Assets/Models/bvrdev_cockpit.skeleton';target.write_bytes((REF/'original/bvrdev.skeleton').read_bytes());outputs[target.relative_to(ROOT).as_posix()]=sha(target)
    material='''import * from "CR_BZBase.material"

material CRV/RedDevilForedeck : CR_BZBaseCockpit
{
    set_texture_alias DiffuseMap bvrdev_D.dds
    set_texture_alias NormalMap bvrdev_N.dds
    set_texture_alias SpecularMap bvrdev_S.dds
    set_texture_alias EmissiveMap bvrdev_E.dds
}
'''
    target=ROOT/'Materials/CR_reddevil_cockpit.material';target.write_text(material,newline='\n');outputs[target.relative_to(ROOT).as_posix()]=hashlib.sha256(material.encode()).hexdigest()
    receipt=dict(schema=1,outputs=outputs,alignment=meta,glass=glass,
        triangles={name:len(i)//3 for name,(d,i) in parts.items()})
    (REF/'cockpit-build.json').write_text(json.dumps(receipt,indent=2)+'\n',newline='\n')
    print('Red Devil cockpit:',receipt['triangles'],'at',meta['povPosition'],'glass',glass)
if __name__=='__main__':build()
