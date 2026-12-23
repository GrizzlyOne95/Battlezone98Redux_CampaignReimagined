"""Build the avrckt cockpit from the modelled NSDF cockpit kit and the tank's own nose."""
import sys as _sys; from pathlib import Path as _Path
_sys.path.insert(0, str(_Path(__file__).resolve().parent))
from pathlib import Path
import argparse,hashlib,json,sys
sys.path.insert(0,str(Path(__file__).resolve().parent.parent))
import avrcktcockpit as cp
from weaponrigs import base_asset_path
ROOT=Path(__file__).resolve().parents[2];REF=ROOT/'References/AVRocketCockpit'
def sha(path):
    data=path.read_bytes()
    return hashlib.sha256(data.replace(b'\r\n',b'\n') if path.suffix=='.material' else data).hexdigest()
def build(game):
    source=base_asset_path(ROOT/'Assets/ModelFixes/avrckt.mesh');skel=Path(game)/'BZ_ASSETS/common/models/avrckt.skeleton'
    parts,s,world,eye,shell,meta=cp.geometry(source,skel)
    model,glass=cp.shared.mesh_bytes(parts,s,world,eye,shell,skeleton_name='avrckt_cockpit.skeleton');outputs={}
    for path,content in [(ROOT/'Assets/Models/avrckt_cockpit.mesh',model),(ROOT/'Assets/Models/avrckt_cockpit.skeleton',skel.read_bytes())]:path.write_bytes(content);outputs[path.relative_to(ROOT).as_posix()]=sha(path)
    text='''import * from "CR_BZBase.material"

material CRV/AVRocketNoseFins : CR_BZBaseCockpit
{
    set_texture_alias DiffuseMap avrckt_D.dds
    set_texture_alias NormalMap avrckt_N.dds
    set_texture_alias SpecularMap avrckt_S.dds
    set_texture_alias EmissiveMap avrckt_E.dds
}
'''
    path=ROOT/'Materials/CR_avrckt_cockpit.material';path.write_text(text,newline='\n');outputs[path.relative_to(ROOT).as_posix()]=sha(path)
    receipt=dict(schema=1,sources=dict(exteriorSha256=sha(source),skeletonSha256=sha(skel)),outputs=outputs,alignment=meta,glass=glass,triangles={n:len(i)//3 for n,(v,i) in parts.items()})
    (REF/'build.json').write_text(json.dumps(receipt,indent=2)+'\n',newline='\n');print('AV rocket cockpit',receipt['triangles'],meta['povPosition'],glass)
if __name__=='__main__':
    parser=argparse.ArgumentParser();parser.add_argument('--game',default=r'C:/Program Files (x86)/GOG Galaxy/Games/Battlezone 98 Redux');build(parser.parse_args().game)
