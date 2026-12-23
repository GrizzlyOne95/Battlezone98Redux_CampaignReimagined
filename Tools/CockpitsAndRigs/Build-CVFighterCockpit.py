"""Reproduce cvfigh's separate cockpit; its panels are the modelled CRA kit."""
import sys as _sys; from pathlib import Path as _Path
_sys.path.insert(0, str(_Path(__file__).resolve().parent))
from pathlib import Path
import sys,json,hashlib,argparse
sys.path.insert(0,str(Path(__file__).resolve().parent.parent))
import cvfighcockpit as cp
from weaponrigs import base_asset_path
ROOT=Path(__file__).resolve().parents[2];REF=ROOT/'References/CVFighterCockpit'
def sha(p):
    data=p.read_bytes()
    return hashlib.sha256(data.replace(b'\r\n',b'\n') if p.suffix=='.material' else data).hexdigest()
def build(game):
    source=base_asset_path(ROOT/'Assets/ModelFixes/cvfigh.mesh');skel=Path(game)/'BZ_ASSETS/common/models/TRO/cvfigh.skeleton'
    parts,s,world,eye,shell,meta=cp.geometry(source,skel)
    # Fit weather glass to the actual cabin, not distant wing/pod surfaces or
    # the backs that cap their cuts. Export all authored geometry as before.
    cabin,indices=parts[cp.MATERIAL];indices=indices[:-meta['wingCapTriangles']*3];glass_parts={cp.MATERIAL:(cabin[:int(indices.max())+1],indices)}
    model,glass=cp.shared.mesh_bytes(parts,s,world,eye,shell,skeleton_name='cvfigh_cockpit.skeleton',glass_parts=glass_parts);meta['glassPolicy']='cabin-only';outputs={}
    for path,content in [(ROOT/'Assets/Models/cvfigh_cockpit.mesh',model),(ROOT/'Assets/Models/cvfigh_cockpit.skeleton',skel.read_bytes())]:path.write_bytes(content);outputs[path.relative_to(ROOT).as_posix()]=sha(path)
    material='''import * from "CR_BZBase.material"

material CRV/CVFighterGuns : CR_BZBaseCockpit
{
    set_texture_alias DiffuseMap cvfigh_d.dds
    set_texture_alias NormalMap cvfigh_N.dds
    set_texture_alias SpecularMap cvfigh_S.dds
    set_texture_alias EmissiveMap cvfigh_e.dds
}
'''
    path=ROOT/'Materials/CR_cvfigh_cockpit.material';path.write_text(material,newline='\n');outputs[path.relative_to(ROOT).as_posix()]=sha(path)
    receipt=dict(schema=1,sources=dict(exteriorSha256=sha(source),skeletonSha256=sha(skel)),outputs=outputs,alignment=meta,glass=glass,triangles={n:len(i)//3 for n,(d,i) in parts.items()})
    (REF/'build.json').write_text(json.dumps(receipt,indent=2)+'\n',newline='\n');print('CV fighter cockpit',receipt['triangles'],meta['povPosition'],glass)
if __name__=='__main__':
    parser=argparse.ArgumentParser();parser.add_argument('--game',default=r'C:/Program Files (x86)/GOG Galaxy/Games/Battlezone 98 Redux');build(parser.parse_args().game)
