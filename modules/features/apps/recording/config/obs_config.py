"""Apply or check declared OBS settings on OBS's writable configuration.

OBS rewrites its profile and scene collection while it runs, so only the keys
the spec declares are enforced; everything else set through the UI survives.
"""

import argparse
import copy
import json
import os
from pathlib import Path
import shutil
import sys
import tempfile
import uuid


MISSING = object()
# Nixpkgs wraps the binary, so the running process is named .obs-wrapped.
OBS_PROCESSES = {"obs", ".obs-wrapped"}


class Missing(Exception):
    """OBS has not created something the spec edits."""


def obs_running(proc=Path("/proc")):
    for comm in proc.glob("[0-9]*/comm"):
        try:
            if comm.read_text().strip() in OBS_PROCESSES:
                return True
        except OSError:
            continue
    return False


def ini_value(value):
    if isinstance(value, bool):
        return "true" if value else "false"
    return str(value)


def merge_ini(text, wanted, changes, label):
    lines = text.splitlines()
    for section, keys in wanted.items():
        header = f"[{section}]"
        if header in lines:
            start = lines.index(header)
        else:
            if lines and lines[-1]:
                lines.append("")
            lines.append(header)
            start = len(lines) - 1
        end = start + 1
        while end < len(lines) and not lines[end].startswith("["):
            end += 1
        for key, value in keys.items():
            value = ini_value(value)
            for index in range(start + 1, end):
                name, separator, current = lines[index].partition("=")
                if separator and name == key:
                    if current != value:
                        changes.append(f"{label} [{section}] {key}: {current} -> {value}")
                        lines[index] = f"{key}={value}"
                    break
            else:
                changes.append(f"{label} [{section}] {key}: unset -> {value}")
                insert = end
                while insert > start + 1 and not lines[insert - 1]:
                    insert -= 1
                lines.insert(insert, f"{key}={value}")
                end += 1
    return "\n".join(lines) + "\n"


def merge_json(target, wanted, changes, label):
    for key, value in wanted.items():
        current = target.get(key, MISSING)
        if isinstance(value, dict) and isinstance(current, dict):
            merge_json(current, value, changes, f"{label}.{key}")
        elif current != value:
            before = "unset" if current is MISSING else json.dumps(current)
            changes.append(f"{label}.{key}: {before} -> {json.dumps(value)}")
            target[key] = copy.deepcopy(value)


def declared(source):
    return {
        "name": source["name"],
        "id": source["id"],
        "versioned_id": source["id"],
        "settings": source["settings"],
        "mixers": source["mixers"],
    }


def new_source(source):
    return {"name": source["name"], "uuid": str(uuid.uuid4()), "id": source["id"], "settings": {}}


def scene_item(source, item_id):
    return {
        "name": source["name"],
        "source_uuid": source["uuid"],
        "visible": True,
        "locked": False,
        "rot": 0.0,
        "align": 5,
        "bounds_type": 0,
        "bounds_align": 0,
        "bounds_crop": False,
        "crop_left": 0,
        "crop_top": 0,
        "crop_right": 0,
        "crop_bottom": 0,
        "id": item_id,
        "group_item_backup": False,
        "pos": {"x": 0.0, "y": 0.0},
        "scale": {"x": 1.0, "y": 1.0},
        "bounds": {"x": 0.0, "y": 0.0},
        "scale_filter": "disable",
        "blend_method": "default",
        "blend_type": "normal",
        "private_settings": {},
    }


def merge_collection(collection, spec, changes, label):
    for channel, wanted in spec["channels"].items():
        if channel not in collection:
            collection[channel] = new_source(wanted)
            changes.append(f"{label} {channel}: created {wanted['name']!r}")
        merge_json(collection[channel], declared(wanted), changes, f"{label} {channel}")

    sources = collection.setdefault("sources", [])
    scene = next((s for s in sources if s.get("id") == "scene" and s.get("name") == spec["scene"]), None)
    if scene is None:
        raise Missing(f"{label}: scene {spec['scene']!r} not found")
    settings = scene.setdefault("settings", {})
    items = settings.setdefault("items", [])
    for wanted in spec["sceneSources"]:
        source = next((s for s in sources if s.get("name") == wanted["name"]), None)
        if source is None:
            source = new_source(wanted)
            sources.append(source)
            changes.append(f"{label} sources: created {wanted['name']!r}")
        merge_json(source, declared(wanted), changes, f"{label} {wanted['name']!r}")
        if not any(item.get("source_uuid") == source["uuid"] for item in items):
            settings["id_counter"] = settings.get("id_counter", 0) + 1
            items.append(scene_item(source, settings["id_counter"]))
            changes.append(f"{label} {spec['scene']!r}: added item {wanted['name']!r}")


def read_json(path):
    return json.loads(path.read_text()) if path.exists() else {}


def write(path, text):
    """Replace atomically, keeping the previous file and its mode."""
    mode = 0o644
    if path.exists():
        shutil.copy2(path, path.with_name(path.name + ".pre-obs-config"))
        mode = path.stat().st_mode & 0o777
    path.parent.mkdir(parents=True, exist_ok=True)
    descriptor, temporary = tempfile.mkstemp(dir=path.parent, prefix=f".{path.name}.")
    with os.fdopen(descriptor, "w") as handle:
        handle.write(text)
    os.chmod(temporary, mode)
    os.replace(temporary, path)


def plan(spec, config_dir):
    """Return the changes and the files that would carry them."""
    profile = config_dir / "basic/profiles" / spec["profile"]
    basic = profile / "basic.ini"
    scenes = config_dir / "basic/scenes" / f"{spec['collection']}.json"
    missing = [path for path in (basic, scenes) if not path.exists()]
    if missing:
        return None, [f"{path} is missing; start OBS once to create it" for path in missing]

    changes = []
    files = {}

    text = basic.read_text()
    merged = merge_ini(text, spec["basic"], changes, "basic.ini")
    if merged != text:
        files[basic] = merged

    for path, wanted, label in (
        (profile / "recordEncoder.json", spec["recordEncoder"], "recordEncoder.json"),
        (config_dir / "plugin_config/obs-websocket/config.json", spec["websocket"], "obs-websocket"),
    ):
        data = read_json(path)
        before = len(changes)
        merge_json(data, wanted, changes, label)
        if len(changes) > before:
            files[path] = json.dumps(data, indent=4) + "\n"

    collection = json.loads(scenes.read_text())
    before = len(changes)
    try:
        merge_collection(collection, spec, changes, scenes.name)
    except Missing as error:
        return None, [str(error)]
    if len(changes) > before:
        files[scenes] = json.dumps(collection, indent=4) + "\n"

    return files, changes


def main(argv=None, running=obs_running):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("spec", type=Path)
    parser.add_argument("config_dir", type=Path)
    parser.add_argument("mode", choices=["apply", "check"])
    args = parser.parse_args(argv)

    spec = json.loads(args.spec.read_text())
    try:
        files, changes = plan(spec, args.config_dir)
    except (OSError, ValueError) as error:
        # A file OBS left unreadable must not fail the activation.
        print(f"obs-config: {error}", file=sys.stderr)
        return 1 if args.mode == "check" else 0
    if files is None:
        print("\n".join(changes), file=sys.stderr)
        return 1 if args.mode == "check" else 0

    if args.mode == "check":
        for change in changes:
            print(f"drift: {change}")
        return 1 if changes else 0

    if not changes:
        return 0
    if running():
        print("OBS is running; not touching its configuration. Close OBS and run: obs-config apply", file=sys.stderr)
        return 0
    try:
        for path, text in files.items():
            write(path, text)
    except OSError as error:
        print(f"obs-config: {error}", file=sys.stderr)
        return 0
    for change in changes:
        print(f"obs-config: {change}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
