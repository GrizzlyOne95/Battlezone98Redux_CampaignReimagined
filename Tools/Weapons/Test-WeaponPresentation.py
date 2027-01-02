"""Content safety checks: coverage, resources and unchanged weapon gameplay."""
from pathlib import Path
import hashlib
import importlib.util
import json
import unittest

ROOT=Path(__file__).resolve().parents[2]
def load(name,file):
    spec=importlib.util.spec_from_file_location(name,Path(__file__).resolve().parent/file)
    module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module);return module
inventory=load('inventory','Inventory-WeaponPresentation.py')
builder=load('builder','Build-WeaponFlashes.py')
casings=load('casings','Build-WeaponCasings.py')
config=json.loads((ROOT/'References/WeaponPresentation/profiles.json').read_text())


class WeaponContentTests(unittest.TestCase):
    def test_inventory_coverage_and_explicit_omissions(self):
        data=json.loads((ROOT/'References/WeaponPresentation/inventory.json').read_text())
        self.assertEqual(set(config['weapons']),{w['odf'] for w in data['weapons']})
        for name,choice in config['weapons'].items():
            with self.subTest(weapon=name):
                self.assertTrue(choice['decision'])
                if choice['profile']:
                    self.assertIn(choice['profile'],config['profiles'])
                else:
                    self.assertNotEqual(choice['decision'],'authored flash')
        for name in ('gminigun','gtminig','gminigna'):
            self.assertEqual(config['weapons'][name]['profile'],'minigun')
        for name in ('gminisov','gtminis','gtminis2'):
            self.assertEqual(config['weapons'][name]['profile'],'chaingun')
        blue=config['profiles']['minigun']['cool'];red=config['profiles']['chaingun']['cool']
        self.assertGreater(blue[2],blue[0]*5);self.assertGreater(red[0],red[2]*5)

    def test_presentation_only_changes(self):
        baselines=json.loads((ROOT/'References/WeaponPresentation/gameplay-baselines.json').read_text())
        for name,expected in baselines.items():
            with self.subTest(weapon=name):
                text=(ROOT/'ODF'/(name+'.odf')).read_text()
                self.assertEqual(text.count(casings.BEGIN),1)
                self.assertEqual(inventory.parse(text)['weaponclass']['casingtype'],config['weapons'][name]['casing_type'])
                text=casings.strip_block(text)
                self.assertEqual(text.count(builder.RECOIL_BEGIN),1 if builder.wants_kick(text) else 0)
                text=builder.strip_recoil(text)
                if not config['weapons'][name]['profile']:
                    digest=hashlib.sha256(json.dumps(inventory.parse(text),sort_keys=True).encode()).hexdigest()
                    self.assertEqual(digest,expected,'gameplay or stock field changed')
                    continue
                self.assertEqual(text.count(builder.BEGIN),1)
                a=text.index(builder.BEGIN);b=text.index(builder.END,a)+len(builder.END)
                source=text[:a]+text[b:]
                digest=hashlib.sha256(json.dumps(inventory.parse(source),sort_keys=True).encode()).hexdigest()
                self.assertEqual(digest,expected,'gameplay or stock field changed')
                parsed=inventory.parse(text)
                self.assertEqual(parsed['weaponclass']['flashoffset'],'0 0 0','no universal avtank barrel offset')
                self.assertTrue((ROOT/'Assets/Models'/parsed['weaponclass']['flashmesh']).is_file())
                self.assertNotIn('flashmesh',parsed.get('gameobjectclass',{}))

    def test_craft_flash_offsets(self):
        data=json.loads(builder.OFFSETS.read_text())['crafts']
        live=builder.craft_slots(ROOT/'ODF',builder.flash_weapons(config))
        self.assertEqual(set(data),set(live),'every flash-carrying craft is measured or explicitly skipped')
        written=0
        for craft,entry in data.items():
            text=(ROOT/'ODF'/(craft+'.odf')).read_text()
            parsed=inventory.parse(text)
            keys={k:v for k,v in parsed.get('craftclass',{}).items() if k.startswith('flashoffset')}
            expected={}
            for n,row in entry['slots'].items():
                with self.subTest(craft=craft,slot=n):
                    self.assertEqual(row['weapon'],live[craft]['slots'][int(n)][0])
                    self.assertNotEqual('offset' in row,'skip' in row,'offset xor skip reason')
                    if 'offset' in row:
                        if 'anchor' in row:
                            # No barrel node: the flash draws at the hardpoint itself.
                            self.assertEqual(row['offset'],[0.0,0.0,0.0])
                        elif not row.get('reviewed_barrel'):
                            self.assertGreaterEqual(row['offset'][2],builder.MIN_TIP)
                        self.assertTrue(all(abs(v)<=20 for v in row['offset']))
                        expected['flashoffset'+n]=' '.join(f'{v:.2f}' for v in row['offset'])
            self.assertEqual(keys,expected,craft)
            self.assertEqual(text.count(builder.CRAFT_BEGIN),1 if expected else 0)
            written+=len(expected)
        self.assertGreater(written,0)
        # The live-fitted avtank barrel tip must be reproduced from the mesh. GC1 sits at the
        # muzzle face since the hardpoint pass (References/Hardpoints/avtank.json), so the tip
        # is 0.04 m across from it (was 0.20 0.10 2.41 from the old turret-root hardpoint).
        self.assertEqual(inventory.parse((ROOT/'ODF/avtank.odf').read_text())['craftclass']['flashoffset1'],'0.04 -0.15 0.00')
        # Weapons keep their natural zero offset; a craft key never lands on a non-flash slot.
        for craft in data:
            game=inventory.parse((ROOT/'ODF'/(craft+'.odf')).read_text())
            for key in game.get('craftclass',{}):
                if key.startswith('flashoffset'):
                    weapon=game['gameobjectclass']['weaponname'+key[len('flashoffset'):]].lower()
                    self.assertIn(weapon,builder.flash_weapons(config))

    def test_rig_flash_offsets_use_native_frame(self):
        # Rig-fit flash_offset is mesh frame (+x = engine -right); flashOffset<N> is native.
        data=json.loads(builder.OFFSETS.read_text())['crafts']
        rigs=json.loads((ROOT/'References/WeaponPresentation/combat-models.json').read_text())['models']
        checked=0
        for craft,entry in data.items():
            for n,row in entry['slots'].items():
                if 'offset' not in row or 'override' in row or 'anchor' in row:
                    continue
                fo=rigs.get(entry['model'],{}).get('bindings',{}).get(row.get('hardpoint','').upper(),{}).get('flash_offset')
                if fo is None:
                    continue
                with self.subTest(craft=craft,slot=n):
                    self.assertEqual(row['offset'],[-fo[0]+0.0,fo[1],fo[2]])
                    checked+=1
        self.assertGreater(checked,0)

    def test_weapon_recoil_kick_is_opt_in(self):
        kicked=set()
        for path in sorted((ROOT/'ODF').glob('*.odf')):
            text=path.read_text(errors='replace')
            weapon=inventory.parse(text).get('weaponclass')
            if not weapon: continue
            with self.subTest(weapon=path.stem):
                if builder.is_machinegun(weapon):
                    self.assertNotIn('recoilkick',weapon,'no machinegun or minigun kicks')
                if weapon.get('wpncategory','').upper()=='CANN' and not builder.is_machinegun(weapon):
                    self.assertEqual(weapon.get('recoilkick'),builder.CANNON_KICK,'every cannon-category weapon kicks')
                    self.assertEqual(text.count(builder.RECOIL_BEGIN),1)
                    kicked.add(path.stem.lower())
                else:
                    self.assertNotIn('recoilkick',weapon)
        self.assertTrue({'gatstab','gspstab','gsatstab','ga7stab'}<=kicked)
        for name in ('gminigun','gtminig','gminigna','gminisov','gtminis'):
            self.assertNotIn('recoilkick',inventory.parse((ROOT/'ODF'/(name+'.odf')).read_text())['weaponclass'])

    def test_every_recoil_slot_default_weapon_has_kick(self):
        combat=load('combat','Build-CombatPresentation.py')
        docs=combat.documents()
        policy=json.loads((ROOT/'References/WeaponPresentation/combat-models.json').read_text())
        armed=combat.armed_units(docs)
        crafts={name for name,unit in armed.items()
                if combat.selected_bindings(unit,docs,policy,config['weapons'])}
        found=set()
        for path in sorted((ROOT/'ODF').glob('*.odf')):
            parsed=inventory.parse(path.read_text(errors='replace'))
            craft=parsed.get('craftclass',{})
            slots=sorted({k[len(prefix):] for k in craft for prefix in ('recoilname','recoilanimation') if k.startswith(prefix)})
            if not slots: continue
            found.add(path.stem.lower())
            for n in slots:
                with self.subTest(craft=path.stem,slot=n):
                    weapon=parsed['gameobjectclass']['weaponname'+n].lower()
                    kick=craft.get('recoilkick'+n)
                    wclass=inventory.parse((ROOT/'ODF'/(weapon+'.odf')).read_text()).get('weaponclass',{})
                    if kick is None:
                        kick=wclass.get('recoilkick')
                    unit=armed.get(path.stem.lower())
                    slot=unit and unit['slots'].get(n)
                    binding=slot and policy['models'][unit['model']]['bindings'].get(slot['hardpoint'].upper(),{})
                    if binding and binding.get('machinegun_kick') is False and builder.is_machinegun(wclass):
                        # Reviewed opt-out: a coax chaingun leaves the cannon barrel still.
                        self.assertIsNone(kick); continue
                    self.assertGreater(float(kick or 0),0,'recoil slot default weapon has a positive kick')
                    self.assertLessEqual(float(kick),4.0)
        self.assertEqual(found,crafts)

    def test_explicit_casing_choices(self):
        for name,choice in config['weapons'].items():
            self.assertIn(choice['casing_type'],('none','small','medium','large'))
            self.assertTrue(choice['casing_decision'])
        for name in ('asplsmg','gblast','gbolt','ghornet','gmortar','gtechno','gammo'):
            self.assertEqual(config['weapons'][name]['casing_type'],'none',name)
        self.assertEqual(config['weapons']['gminigun']['casing_type'],'small')
        self.assertEqual(config['weapons']['gatstab']['casing_type'],'medium')
        self.assertEqual(config['weapons']['gspstab']['casing_type'],'large')
        example=(ROOT/'ODF/gminigun.odf').read_text()
        self.assertIn('// casingMesh = "mymod_brass.mesh"',example)
        self.assertIn('unit length 1 along local +Z',example)
        selected=dict(config['weapons']['gminigun'],casing_mesh='MyMod/Brass.mesh')
        generated=casings.authored_odf(example,selected)
        self.assertEqual(inventory.parse(generated)['weaponclass']['casingmesh'],'MyMod/Brass.mesh')
        self.assertEqual(casings.authored_odf(generated,selected),generated)

    def test_generated_assets_and_material_contract(self):
        builder.build(ROOT/'ODF',True)
        casings.build(ROOT/'ODF',True)
        material=(ROOT/'Materials/cr_muzzle.material').read_text()
        program=(ROOT/'Shaders/cr_muzzle.program').read_text()
        for name,p in config['profiles'].items():
            self.assertIn('material CR/Muzzle/'+name+' :',material)
            self.assertGreater(p['duration'],0)
            for channel in ('cool','hot'):
                self.assertEqual(len(p[channel]),3)
                self.assertTrue(all(0<=v<=1 for v in p[channel]))
        for target in ('vs_4_0','ps_4_0','vs_3_0','ps_3_0'):
            self.assertIn(target,program)
        self.assertIn('custom 1344',program)
        self.assertIn('depth_write off',material)
        self.assertTrue((ROOT/'Assets/Textures/crmf_flame.png').is_file())
        # A complete barrel is a candidate only; hull/locomotion roots are never
        # auto-selected or enabled just because they own a muzzle hardpoint.
        self.assertNotIn('recoilName', ''.join((ROOT/'ODF'/(n+'.odf')).read_text()
            for n in config['weapons'] if config['weapons'][n]['profile']))


if __name__=='__main__': unittest.main()
