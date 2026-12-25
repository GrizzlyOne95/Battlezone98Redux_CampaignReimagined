#!/usr/bin/env python3
"""Validate Battlezone 98 Redux Campaign Reimagined repository invariants.

This validator intentionally focuses on engine/project constraints that can be
checked without a live Battlezone runtime. Runtime behavior remains covered by
GOG/Steam qualification before publishing.
"""

from __future__ import annotations

import hashlib
import json
import os
import re
import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
EXCLUDED_PARTS = {".git", "Local", "References", "_deps"}
STRICT_ENGINE_EXTENSIONS = {".odf", ".wav", ".trn", ".bzn"}
# HoverCraftClass sound-name buffers are char[16] (15 characters plus NUL).
HOVER_SOUND_MAX = 15
HOVER_SOUND_RE = re.compile(
    r'^\s*(?P<key>soundThrust|soundTurbo|soundFly)\s*=\s*"?(?P<value>[^"\r\n;/]*)',
    re.IGNORECASE | re.MULTILINE,
)
EXTERNAL_LUA_MODULES = {"bzfile", "exu"}
STOCK_API_DEFINITION_FILES = {"scripts/scriptutils.lua"}
# Shared with ExtraUtilities, BZR-OpenShim and bzfile. SHA-256 of the file
# bytes with CRLF normalised to LF; every repository pins the same values.
SHARED_BZR_DOCS = {
    "Docs/BZR_LUA_AGENT_REFERENCE.md":
        "903e6410f3312c59d7b21445d7534f0f2f5399a9d3ccf3755a4c8f7ca861ad53",
    "Docs/BZR_PLATFORM_COMPATIBILITY.md":
        "b9af9f6452996080a046949f3164e102ec8aa4eefaa9d0c4b8d194e52b516fb3",
}

# Missions whose co-op doc says "Status: **host-tested only**" carry this tag on every listing name (BZR #1315).
PREVIEW_TAG = " (Preview)"
HOST_TESTED_RE = re.compile(r"Status:\s+\*\*host-tested only\*\*")

# Tester-only files (BZR #1321): the debug start request must never reach a player's install.
DEBUG_ONLY_FILES = {"campaignreimagined_debug.cfg"}


def project_files():
    for path in ROOT.rglob("*"):
        if not path.is_file():
            continue
        try:
            relative = path.relative_to(ROOT)
        except ValueError:
            continue
        if any(part in EXCLUDED_PARTS for part in relative.parts):
            continue
        yield path, relative


def strip_lua_comments(text: str) -> str:
    # Remove long comments first, then line comments. This is deliberately
    # conservative: it is only used to detect forbidden language constructs.
    # Source ports retain C++ in Lua long comments, including [=[ and [==[.
    # Match the closing delimiter's equals count so inactive C++ is not
    # diagnosed as Lua syntax (for example the misn07 source's "goto").
    text = re.sub(r"--\[(=*)\[.*?\]\1\]", "", text, flags=re.DOTALL)
    return re.sub(r"--[^\r\n]*", "", text)


def check_case_collisions(files) -> list[str]:
    errors: list[str] = []
    seen: dict[str, Path] = {}
    for _path, relative in files:
        key = str(relative).replace("\\", "/").casefold()
        previous = seen.get(key)
        if previous is not None and previous != relative:
            errors.append(f"case-insensitive path collision: {previous} <-> {relative}")
        else:
            seen[key] = relative
    return errors


def check_engine_filenames(files) -> list[str]:
    errors: list[str] = []
    for _path, relative in files:
        suffix = relative.suffix.casefold()
        if suffix == ".odf" and len(relative.stem) > 8:
            errors.append(
                f"ODF filename exceeds the engine 8-character basename limit: {relative}"
            )
    return errors


def check_hover_sound_name_length(files) -> list[str]:
    """HoverCraftClass keeps soundThrust/soundTurbo/soundFly in char[16] buffers
    (BZR-OpenShim src/patches/tracked_vehicle_class.cpp), so a value over 15
    characters, ".wav" included, is truncated and the loop goes silent."""
    errors: list[str] = []
    for path, relative in files:
        if relative.suffix.casefold() != ".odf":
            continue
        text = path.read_text(encoding="utf-8", errors="replace")
        for match in HOVER_SOUND_RE.finditer(text):
            value = match.group("value").strip()
            if len(value) > HOVER_SOUND_MAX:
                errors.append(
                    f"{relative}: {match.group('key')} '{value}' is {len(value)} characters; "
                    f"the engine buffer holds {HOVER_SOUND_MAX}"
                )
    return errors


def check_mission_stem_length(files) -> list[str]:
    """Redux's Lua mission loader copies only the first 8 characters of the BZN stem (FUN_005090a0), so a
    longer stem looks for a truncated script name and the mission's Lua never runs."""
    scripts = {relative.stem.casefold() for _path, relative in files
               if relative.parts[:1] == ("Scripts",) and relative.suffix.casefold() == ".lua"}
    errors: list[str] = []
    for _path, relative in files:
        if (relative.parts[:1] == ("Missions",) and relative.suffix.casefold() == ".bzn"
                and len(relative.stem) > 8 and relative.stem.casefold() in scripts):
            errors.append(
                f"mission BZN stem exceeds the engine 8-character limit (Redux copies only the first 8 "
                f"characters when loading the mission Lua, so {relative.stem}.lua never runs): {relative}"
            )
    return errors


def check_mission_require_length(files) -> list[str]:
    """A mission chunk has no mod directory on package.path, and the asset searcher cuts a module name to 11
    characters, so a longer name is unreachable until RequireFix.Initialize has added the mod's paths."""
    missions = {relative.stem.casefold() for _path, relative in files
                if relative.parts[:1] == ("Missions",) and relative.suffix.casefold() == ".bzn"}
    errors: list[str] = []
    for path, relative in files:
        if (relative.parts[:1] != ("Scripts",) or relative.suffix.casefold() != ".lua"
                or relative.stem.casefold() not in missions):
            continue
        text = path.read_text(encoding="utf-8", errors="replace")
        found = re.search(r'(?:RequireFix|crreqfix)"?\)?\s*\.\s*Initialize', text)
        fix = found.start() if found else -1
        for match in re.finditer(r"""^[^-\r\n]*?\brequire\s*\(?\s*["']([\w.]+)["']""", text, re.MULTILINE):
            name = match.group(1)
            if len(name) > 11 and (fix < 0 or match.start() < fix):
                errors.append(
                    f"mission Lua requires '{name}' (over the 11-character asset limit) before "
                    f"RequireFix.Initialize: {relative}"
                )
                break
    return errors


def check_requirefix_unique_name(files) -> list[str]:
    """Other mods ship their own RequireFix.lua and Redux resolves a bare require by name across every enabled
    mod, so CR must require its own copy as "crreqfix"; only the Scripts/RequireFix.lua shim may use the old name."""
    errors: list[str] = []
    for path, relative in files:
        if relative.suffix.casefold() != ".lua" or relative.as_posix().casefold() == "scripts/requirefix.lua":
            continue
        if relative.parts[:1] not in (("Scripts",), ("Missions",)):
            continue
        text = path.read_text(encoding="utf-8", errors="replace")
        if re.search(r"""\brequire\s*\(?\s*["']RequireFix["']""", text):
            errors.append(f'requires "RequireFix" (a foreign copy can load instead); use "crreqfix": {relative}')
    return errors


def check_lua(files) -> tuple[list[str], list[str]]:
    errors: list[str] = []
    warnings: list[str] = []

    lua_files = [(path, relative) for path, relative in files if relative.suffix.casefold() == ".lua"]
    local_module_names: set[str] = set()
    local_module_paths: set[str] = set()
    for _path, relative in lua_files:
        local_module_names.add(relative.stem.casefold())
        without_suffix = relative.with_suffix("")
        local_module_paths.add(".".join(without_suffix.parts).casefold())
        if without_suffix.parts and without_suffix.parts[0].casefold() == "scripts":
            local_module_paths.add(".".join(without_suffix.parts[1:]).casefold())

    asset_literal = re.compile(
        r"(?P<quote>['\"])(?P<value>[^'\"\r\n]+\.(?:odf|wav|trn|bzn))(?P=quote)",
        flags=re.IGNORECASE,
    )
    require_literal = re.compile(
        r"\brequire\s*\(?\s*['\"]([^'\"]+)['\"]",
        flags=re.IGNORECASE,
    )

    for path, relative in lua_files:
        text = path.read_text(encoding="utf-8", errors="replace")
        code = strip_lua_comments(text)
        relative_key = relative.as_posix().casefold()

        # scriptutils.lua is the stock/editor API declaration file. It must
        # document ObjectiveObjects() even though project gameplay code must not
        # call the engine-broken iterator.
        if relative_key not in STOCK_API_DEFINITION_FILES and re.search(r"\bObjectiveObjects\s*\(", code):
            errors.append(f"broken ObjectiveObjects() iterator used in {relative}")
        if re.search(r"\bgoto\b", code):
            errors.append(f"Lua 5.1-incompatible goto used in {relative}")
        if re.search(r"::[A-Za-z_][A-Za-z0-9_]*::", code):
            errors.append(f"Lua label syntax used in {relative}")

        for match in asset_literal.finditer(code):
            value = match.group("value").replace("\\", "/")
            leaf = value.rsplit("/", 1)[-1]
            stem, dot, ext = leaf.rpartition(".")
            if dot and f".{ext.casefold()}" in STRICT_ENGINE_EXTENSIONS and len(stem) > 8:
                errors.append(
                    f"Lua references engine file with basename >8 chars in {relative}: {value}"
                )

        for module in require_literal.findall(code):
            normalized = module.replace("/", ".").casefold()
            leaf = normalized.rsplit(".", 1)[-1]
            if normalized in EXTERNAL_LUA_MODULES or leaf in EXTERNAL_LUA_MODULES:
                continue
            if normalized in local_module_paths or leaf in local_module_names:
                continue
            # Battlezone and Workshop DLLs can provide modules that are not
            # repository files. Surface these for review without blocking CI.
            warnings.append(f"unresolved/external require in {relative}: {module}")

    return errors, sorted(set(warnings))


def _load_shipping_lock() -> tuple[list[dict], list[str]]:
    lock_path = ROOT / "Shipping" / "shipping.lock.json"
    if not lock_path.exists():
        return [], ["Shipping/shipping.lock.json is missing"]
    try:
        data = json.loads(lock_path.read_text(encoding="utf-8-sig"))
    except (OSError, json.JSONDecodeError) as exc:
        return [], [f"Shipping/shipping.lock.json is unreadable: {exc}"]
    entries = data.get("files")
    if not isinstance(entries, list):
        return [], ["Shipping/shipping.lock.json has no 'files' list"]
    return entries, []


def check_shipping_lock_resolves() -> list[str]:
    """Every row in the shipping lock must name a file that exists.

    The lock is the definition of what the campaign installs, and the deploy
    copies exactly what it lists. A row for a file the repository does not have
    is a broken install for anyone who clones fresh -- and worse, regenerating
    the lock on such a clone quietly *deletes* those rows, because -bless
    rebuilds membership by scanning disk.

    That is not hypothetical. Assets/chunkMeshes_capped was gitignored as
    "regenerated from Assets/chunkMeshes" long after the meshes it would have
    been regenerated from were deleted, so 1532 shipped files lived only in one
    developer's worktree. A -bless from a fresh clone dropped all 1532 rows and
    the loss had to be spotted by eye in a 21,000-line diff.
    """
    entries, errors = _load_shipping_lock()
    missing = []
    for entry in entries:
        source = entry.get("source")
        if not source:
            errors.append("shipping lock has a row with no 'source'")
            continue
        normalized = source.replace(chr(92), "/")
        if not (ROOT / normalized.replace("/", os.sep)).exists():
            missing.append(source)

    if missing:
        errors.append(
            f"shipping lock names {len(missing)} file(s) that do not exist; "
            f"a fresh clone cannot deploy them and -bless would silently drop "
            f"them. First few: {', '.join(missing[:5])}")
    return errors



def check_debug_only_files_never_ship(files, entries=None) -> list[str]:
    """campaignReimagined_debug.cfg asks a mission to start at a later phase (Scripts/CRDebugStart.lua). Testers
    write it in their own game folder; a copy in the repository or a shipping-lock row would switch the jump on for
    every player, so neither is allowed."""
    errors: list[str] = []
    for _path, relative in files:
        if relative.name.casefold() in DEBUG_ONLY_FILES:
            errors.append(f"tester-only file is in the repository (it must never ship): {relative.as_posix()}")
    if entries is None:
        entries, _ = _load_shipping_lock()
    for entry in entries:
        for key in ("source", "runtime"):
            value = str(entry.get(key) or "").replace(chr(92), "/")
            if value.rsplit("/", 1)[-1].casefold() in DEBUG_ONLY_FILES:
                errors.append(f"shipping lock ships the tester-only file {value} ({key})")
    return errors


def check_no_shipped_stock_mission_names(entries=None) -> list[str]:
    """The engine finds a mission's BZN by name in every mod folder, so a shipped CR .bzn or mission-listing .ini
    named like a stock or bundled mission replaces it outside CR (Tools/Release/stock_mission_names.txt). Terrain
    companions (.hg2/.trn/.mat/.lgt) are only read while a CR mission has the CR folder mounted and may keep stock
    names."""
    names_path = ROOT / "Tools" / "Release" / "stock_mission_names.txt"
    stock = {
        line.strip().casefold().removesuffix(".bzn")
        for line in names_path.read_text(encoding="utf-8").splitlines()
        if line.strip() and not line.startswith("#")
    }
    if entries is None:
        entries, _ = _load_shipping_lock()
    errors: list[str] = []
    for entry in entries:
        runtime = str(entry.get("runtime") or "").replace(chr(92), "/").rsplit("/", 1)[-1].casefold()
        stem, _, ext = runtime.rpartition(".")
        if ext in ("bzn", "ini") and stem in stock:
            errors.append(f"shipping lock ships {runtime}, which shadows the stock mission {stem}.bzn; rename it (e.g. {stem}cr.{ext})")
    return errors


def check_shipped_materials_ship_their_textures(files) -> list[str]:
    """A shipped material must not reference a repo texture the lock omits.

    A new file is excluded from the deploy until the lock names it. Ship a
    material that points at a texture which is in the repository but not in the
    lock and the deploy updates the material, copies no texture, and leaves the
    install referencing something that is not there -- strictly worse than the
    placeholder it replaced.

    That happened with the weather art: CR_reactive.material was updated to
    cr_dust.dds and friends, and the first deploy reported "0 added".

    Only textures that exist in this repository are checked. A material naming
    a stock engine texture such as smoke.png is fine and is not our business.
    """
    entries, errors = _load_shipping_lock()
    if errors:
        return []  # check_shipping_lock_resolves reports lock problems.

    shipped = {e.get("source", "").replace(chr(92), "/") for e in entries}
    by_name: dict[str, str] = {}
    for _path, relative in files:
        by_name.setdefault(relative.name.lower(), str(relative))

    pattern = re.compile(
        r"^\s*(?:set_texture_alias\s+\S+|texture)\s+(\S+)", re.MULTILINE)

    problems: list[str] = []
    for path, relative in files:
        if path.suffix.lower() != ".material":
            continue
        if str(relative).replace(os.sep, "/") not in shipped:
            continue  # not a shipped material
        try:
            text = path.read_text(encoding="utf-8", errors="replace")
        except OSError:
            continue
        for texture in set(pattern.findall(text)):
            located = by_name.get(texture.lower())
            if located is None:
                continue  # stock engine texture, not ours
            if located.replace(os.sep, "/") not in shipped:
                problems.append(
                    f"{relative} references {texture}, which exists at "
                    f"{located} but is not in the shipping lock")

    return sorted(set(problems))


def check_shared_bzr_docs() -> list[str]:
    """The shared BZR documents must match the copies pinned in every sibling.

    ExtraUtilities, BZR-OpenShim, Campaign Reimagined and bzfile keep these
    two documents byte-identical. Each repository pins the same hashes, so an
    edit made in only one of them fails that repository's CI. Hashes are taken
    after normalising CRLF to LF so Windows and Linux checkouts agree.
    """
    errors: list[str] = []
    for relative, expected in SHARED_BZR_DOCS.items():
        path = ROOT / relative
        try:
            body = path.read_bytes().replace(b"\r\n", b"\n")
        except OSError as exc:
            errors.append(f"{relative} is unreadable: {exc}")
            continue
        actual = hashlib.sha256(body).hexdigest()
        if actual != expected:
            errors.append(
                f"{relative} no longer matches the shared copy (sha256 {actual}). "
                "Make the same change in ExtraUtilities, BZR-OpenShim, Campaign "
                "Reimagined and bzfile, then update the pinned hashes in each "
                "repository's check.")
    return errors


def check_openshim_manifest_assets() -> list[str]:
    """Validate the assetSets/assetFiles sections of Scripts/OpenShimManifest.lua.

    The shape is always checked. When the sibling-supplied asset directories
    exist locally, the per-file hashes and the set hash (files sorted ordinally
    by lowercased path, one "<path>|<sha256>|<size>" LF-terminated line each)
    are recomputed too.
    """
    path = ROOT / "Scripts" / "OpenShimManifest.lua"
    try:
        text = path.read_text(encoding="utf-8")
    except OSError as exc:
        return [f"Scripts/OpenShimManifest.lua is unreadable: {exc}"]

    set_re = re.compile(
        r'^\s+(\w+) = \{ source = "([^"]+)", destination = "([^"]+)", '
        r'sha256 = "([0-9a-f]{64})", files = (\d+) \},\r?$', re.M)
    file_re = re.compile(
        r'^\s+\{ set = "(\w+)", path = "([^"]+)", sha256 = "([0-9a-f]{64})", '
        r'size = (\d+) \},\r?$', re.M)
    path_re = re.compile(r"[A-Za-z0-9_.-]+(?:\\[A-Za-z0-9_.-]+)*")
    sets_block = re.search(r"^    assetSets = \{\r?\n(.*?)^    \},", text, re.M | re.S)
    files_block = re.search(r"^    assetFiles = \{\r?\n(.*?)^    \},", text, re.M | re.S)
    if not sets_block or not files_block:
        return ["Scripts/OpenShimManifest.lua lacks assetSets/assetFiles; regenerate it "
                "with Manage-CampaignFiles.ps1."]

    errors: list[str] = []
    sets: dict[str, dict] = {}
    for name, source, destination, digest, count in set_re.findall(sets_block.group(1)):
        sets[name] = {"source": source.replace("\\\\", "\\"),
                      "destination": destination.replace("\\\\", "\\"),
                      "sha256": digest, "files": int(count), "entries": []}
    for name in ("renderer", "customWidgets"):
        if name not in sets:
            errors.append(f"OpenShimManifest.lua assetSets is missing '{name}'.")
    for set_name, rel, digest, size in file_re.findall(files_block.group(1)):
        if set_name not in sets:
            errors.append(f"OpenShimManifest.lua asset file references unknown set '{set_name}'.")
            continue
        raw = rel.replace("\\\\", "\\")
        if not path_re.fullmatch(raw) or ".." in raw:
            errors.append(f"OpenShimManifest.lua asset path '{raw}' has disallowed characters.")
            continue
        sets[set_name]["entries"].append((raw, digest, int(size)))

    for name, info in sets.items():
        entries = info["entries"]
        keys = [entry[0].lower() for entry in entries]
        if keys != sorted(keys):
            errors.append(f"OpenShimManifest.lua '{name}' files are not sorted by lowercased path.")
        if len(set(keys)) != len(keys):
            errors.append(f"OpenShimManifest.lua '{name}' has duplicate paths.")
        if info["files"] != len(entries):
            errors.append(f"OpenShimManifest.lua '{name}' declares {info['files']} files "
                          f"but lists {len(entries)}.")
        # The widget art is staged under OpenShimPayload\ui (outside every content
        # folder) and installed by OpenShim into <game>\openshim\ui.
        expected_source, expected_destination = {
            "customWidgets": ("OpenShimPayload\\ui", "openshim\\ui"),
        }.get(name, (info["source"], info["source"]))
        if info["source"] != expected_source or info["destination"] != expected_destination:
            errors.append(f"OpenShimManifest.lua '{name}' source/destination must be "
                          f"'{expected_source}' -> '{expected_destination}'.")

        root = ROOT / info["source"].replace("\\", "/")
        if not root.is_dir():
            continue  # sibling-supplied tree is absent from this checkout
        # The manager stages the renderer set as "<name>.payload" (so the game's
        # resource indexer never sees a second copy); the manifest lists, and
        # OpenShim installs, the plain name.
        stored_suffix = ".payload" if name == "renderer" else ""
        verified = True
        for raw, digest, size in entries:
            try:
                # UI files the game would index are stored the same way.
                suffix = ".payload" if name == "customWidgets" and raw.lower().endswith(
                    (".dds", ".hlsl", ".material", ".mesh", ".program")) else stored_suffix
                data = (root / (raw.replace("\\", "/") + suffix)).read_bytes()
            except OSError:
                verified = False
                errors.append(f"OpenShimManifest.lua '{name}' file '{raw}' is missing locally.")
                continue
            if hashlib.sha256(data).hexdigest() != digest or len(data) != size:
                verified = False
                errors.append(f"OpenShimManifest.lua '{name}' file '{raw}' no longer matches "
                              "its manifest hash or size; regenerate the manifest.")
        if verified:
            listing = "".join(f"{raw.lower()}|{digest}|{size}\n"
                              for raw, digest, size in entries)
            if hashlib.sha256(listing.encode("ascii")).hexdigest() != info["sha256"]:
                errors.append(f"OpenShimManifest.lua '{name}' set hash does not match its files.")
    return errors


VC_RUNTIME_DLL = re.compile(r"^(msvcp\d|msvcr\d|vcruntime\d|concrt\d|ucrtbase|api-ms-win-crt-)", re.IGNORECASE)


def pe_imports(data: bytes) -> list[str]:
    """DLL names in a PE file's import and delay-import tables."""
    if data[:2] != b"MZ":
        raise ValueError("not a PE file")
    pe = struct.unpack_from("<I", data, 0x3C)[0]
    if data[pe:pe + 4] != b"PE\0\0":
        raise ValueError("not a PE file")
    section_count, optional_size = struct.unpack_from("<H12xH", data, pe + 6)
    optional = pe + 24
    directories = optional + (112 if struct.unpack_from("<H", data, optional)[0] == 0x20B else 96)
    sections = [struct.unpack_from("<4I", data, optional + optional_size + 40 * i + 8)
                for i in range(section_count)]

    def offset(rva: int) -> int:
        for virtual_size, address, raw_size, raw in sections:
            if address <= rva < address + max(virtual_size, raw_size):
                return rva - address + raw
        raise ValueError(f"RVA {rva:#x} is outside every section")

    names = []
    # (directory index, descriptor size, offset of the name RVA in a descriptor)
    for index, size, name_field in ((1, 20, 12), (13, 32, 4)):
        table = struct.unpack_from("<I", data, directories + 8 * index)[0]
        if not table:
            continue
        entry = offset(table)
        while name_rva := struct.unpack_from("<I", data, entry + name_field)[0]:
            start = offset(name_rva)
            names.append(data[start:data.index(b"\0", start)].decode("ascii"))
            entry += size
    return names


def check_bundled_natives_need_no_vc_runtime() -> list[str]:
    """Players must never need a VC++ redistributable: without it, a DLL that
    imports the runtime can keep the game from starting at all."""
    errors = []
    binaries = [path for path in sorted((ROOT / "Bin").rglob("*")) if path.suffix.lower() in (".dll", ".exe")]
    if not binaries:
        errors.append("Bin holds no .dll or .exe, so the VC++ runtime check tested nothing.")
    for path in binaries:
        relative = path.relative_to(ROOT).as_posix()
        try:
            imports = pe_imports(path.read_bytes())
        except (OSError, ValueError, struct.error) as exc:
            errors.append(f"{relative}: cannot read its imports: {exc}")
            continue
        runtime = [name for name in imports if VC_RUNTIME_DLL.match(name)]
        if runtime:
            errors.append(f"{relative} needs the VC++ redistributable ({', '.join(runtime)}); link it with /MT.")
    return errors


def coop_doc_mission(stem: str) -> str:
    """Docs/<STEM>_COOP.md -> mission stem: BDMISN01 -> bd01cr, CHMISN01 -> ch01cr, MISNS1 -> misns1cr."""
    match = re.fullmatch(r"(BD|CH)MISN(\d\d)", stem)
    if match:
        return f"{match[1].lower()}{match[2]}cr"
    return stem.lower() + "cr"


def ini_sections(text: str) -> dict[str, str]:
    sections: dict[str, str] = {}
    name = ""
    for line in text.splitlines():
        header = re.match(r"^\s*\[([^\]]+)\]", line)
        if header:
            name = header[1].strip().upper()
            sections.setdefault(name, "")
        else:
            sections[name] = sections.get(name, "") + line + "\n"
    return sections


def ini_value(body: str, key: str) -> str | None:
    match = re.search(r'^\s*' + key + r'\s*=\s*"([^"\r\n]*)"', body, re.MULTILINE | re.IGNORECASE)
    return match[1] if match else None


def check_preview_marking(root: Path = ROOT) -> list[str]:
    """Untested missions say so where players pick them (BZR #1315).

    A mission whose Docs/<NAME>_COOP.md status reads "host-tested only" ends every listing name with " (Preview)":
    its multiplayer INI (Config/<mission>.ini) and its entry in a campaign INI (the [MISSIONn] whose missionBZN is
    <mission>.bzn). Every other listing has no tag, so the tag goes when the doc's status changes. Only names
    change; campaignID and file names stay, so saves keep their campaign.
    """
    errors: list[str] = []
    preview: dict[str, str] = {}
    for doc in sorted((root / "Docs").glob("*_COOP.md")):
        if HOST_TESTED_RE.search(doc.read_text(encoding="utf-8", errors="replace")):
            preview[coop_doc_mission(doc.stem[:-len("_COOP")])] = doc.name
    listed: set[str] = set()
    for ini in sorted((root / "Config").glob("*.ini")):
        sections = ini_sections(ini.read_text(encoding="utf-8", errors="replace"))
        map_type = (ini_value(sections.get("WORKSHOP", ""), "mapType") or "").lower()
        names: list[tuple[str, str, str]] = []
        if map_type == "multiplayer":
            name = ini_value(sections.get("DESCRIPTION", ""), "missionName")
            if name is not None:
                names.append((ini.stem.lower(), name, f"Config/{ini.name} [DESCRIPTION]"))
        elif map_type == "campaign":
            for section, body in sections.items():
                bzn = ini_value(body, "missionBZN") if section.startswith("MISSION") else None
                name = ini_value(body, "missionName")
                if bzn and name is not None:
                    names.append((Path(bzn).stem.lower(), name, f"Config/{ini.name} [{section}]"))
        for mission, name, where in names:
            listed.add(mission)
            if mission in preview and not name.endswith(PREVIEW_TAG):
                errors.append(f'{where} missionName "{name}" needs the "{PREVIEW_TAG.strip()}" tag: '
                              f"Docs/{preview[mission]} says host-tested only.")
            elif mission not in preview and PREVIEW_TAG.strip() in name:
                errors.append(f'{where} missionName "{name}" is tagged Preview, but no co-op doc marks '
                              f"{mission} host-tested only; drop the tag.")
    for mission, doc in sorted(preview.items()):
        if mission not in listed:
            errors.append(f"Docs/{doc} says host-tested only, but no Config INI lists {mission}.")
    return errors


def main() -> int:
    files = list(project_files())
    errors: list[str] = []
    errors.extend(check_shared_bzr_docs())
    errors.extend(check_openshim_manifest_assets())
    errors.extend(check_bundled_natives_need_no_vc_runtime())
    errors.extend(check_case_collisions(files))
    errors.extend(check_engine_filenames(files))
    errors.extend(check_hover_sound_name_length(files))
    errors.extend(check_mission_stem_length(files))
    errors.extend(check_mission_require_length(files))
    errors.extend(check_requirefix_unique_name(files))
    lua_errors, warnings = check_lua(files)
    errors.extend(lua_errors)
    errors.extend(check_shipping_lock_resolves())
    errors.extend(check_shipped_materials_ship_their_textures(files))
    errors.extend(check_preview_marking())
    errors.extend(check_debug_only_files_never_ship(files))
    errors.extend(check_no_shipped_stock_mission_names())

    print(f"Validated {len(files)} repository files.")
    if warnings:
        print("\nDependency notes (non-fatal; may be engine/Workshop modules):")
        for warning in warnings:
            print(f"  WARN: {warning}")

    if errors:
        print("\nCampaign repository validation FAILED:", file=sys.stderr)
        for error in errors:
            print(f"  ERROR: {error}", file=sys.stderr)
        return 1

    print("Campaign repository invariants passed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

