"""Rebuild the POV-fitted CRA bomber cockpit; its panels are the modelled CRA kit."""
import sys as _sys; from pathlib import Path as _Path
_sys.path.insert(0, str(_Path(__file__).resolve().parent))
from pathlib import Path
import argparse,hashlib,json,sys
import numpy as np
sys.path.insert(0,str(Path(__file__).resolve().parent.parent))
import cvhrazcockpit as cp
from weaponrigs import base_asset_path
ROOT=Path(__file__).resolve().parents[2];REF=ROOT/'References/CVBomberCockpit'
def sha(path):
    data=path.read_bytes()
    return hashlib.sha256(data.replace(b'\r\n',b'\n') if path.suffix=='.material' else data).hexdigest()
def build(game):
    source=base_asset_path(ROOT/'Assets/ModelFixes/cvhraz.mesh');skel=Path(game)/'BZ_ASSETS/common/models/TRO/cvhraz.skeleton'
    parts,s,world,eye,shell,meta=cp.geometry(source,skel)
    model,glass=cp.shared.mesh_bytes(parts,s,world,eye,shell,skeleton_name='cvhraz_cockpit.skeleton');outputs={}
    for path,content in [(ROOT/'Assets/Models/cvhraz_cockpit.mesh',model),(ROOT/'Assets/Models/cvhraz_cockpit.skeleton',skel.read_bytes())]:path.write_bytes(content);outputs[path.relative_to(ROOT).as_posix()]=sha(path)
    material='''import * from "CR_BZBase.material"

material CRV/CVBomberShoulders : CR_BZBaseCockpit
{
    set_texture_alias DiffuseMap cvhraz_d.dds
    set_texture_alias NormalMap cvhraz_N.dds
    set_texture_alias SpecularMap cvhraz_S.dds
    set_texture_alias EmissiveMap cvhraz_e.dds
}
'''
    path=ROOT/'Materials/CR_cvhraz_cockpit.material';path.write_text(material,newline='\n');outputs[path.relative_to(ROOT).as_posix()]=sha(path)
    old=cp.shared.read_mesh(source).submesh_list[1];p=cp.shared.values(old.vertex_data,cp.shared.om.VES.POSITION);before=p[old.index_array.reshape(-1,3)]
    after=np.concatenate([d[:,:3][i.reshape(-1,3)] for d,i in parts.values()]);origin,R=world[eye.handle]
    coverage=dict(method='97x55 one-sided perspective screen samples; vertical FOV 64, aspect 16/9, no weather/HUD',before=cp.view_coverage(before,origin,R),after=cp.view_coverage(after,origin,R))
    receipt=dict(schema=1,sources=dict(exteriorSha256=sha(source),skeletonSha256=sha(skel)),outputs=outputs,alignment=meta,glass=glass,triangles={n:len(i)//3 for n,(v,i) in parts.items()},screenObstruction=coverage)
    (REF/'build.json').write_text(json.dumps(receipt,indent=2)+'\n',newline='\n');print('CV bomber cockpit',receipt['triangles'],meta['povPosition'],glass,coverage)
if __name__=='__main__':
    parser=argparse.ArgumentParser();parser.add_argument('--game',default=r'C:/Program Files (x86)/GOG Galaxy/Games/Battlezone 98 Redux');build(parser.parse_args().game)
