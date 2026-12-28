#!/usr/bin/env python3
"""Checks the plugins, and writes the index that the app reads.

  python3 tools/catalog.py                  checks only
  python3 tools/catalog.py --base DIR       also checks that a changed plugin has another version than in DIR
  python3 tools/catalog.py --index COMMIT   prints the index
"""
import argparse
import hashlib
import json
import pathlib
import re
import subprocess
import sys
import xml.etree.ElementTree as ElementTree

PLUGINS = pathlib.Path(__file__).parent.parent / "plugins"
HEADER = re.compile(r"^--\s*@(\w+)\b(.*)$")
FILE = re.compile(r"[a-z0-9_]+\.lua")
MAX_ICON = 16384
DRAWN = {"svg", "g", "path", "rect", "circle", "ellipse", "line", "polyline", "polygon", "title", "desc"}
NEEDED = ("name", "description", "author", "version", "access")
ACCESS = re.compile(
    r"none|battery|fullscreen|location|network:[A-Za-z0-9][A-Za-z0-9.-]*"
    r"|broadcast:[A-Za-z0-9_.]+|notifications(\.act)?(:[A-Za-z0-9_.]+)?"
)


def header(code):
    """As in the app: the comments before any code."""
    lines = []
    for line in code.decode("utf-8").splitlines():
        line = line.strip()
        if line and not line.startswith("--"):
            break
        lines.append(line)
    values = []
    for index, line in enumerate(lines):
        found = HEADER.match(line)
        if found:
            word, value = found[1], found[2].strip()
            values.append((word, icon(value, lines[index + 1:]) if word == "icon" else value))
    return values


def icon(start, following):
    """An SVG can go on in the next comments, up to its end."""
    taken = [start]
    for line in following:
        if "</svg>" in taken[-1] or not line.startswith("--") or HEADER.match(line):
            break
        taken.append(line[2:].strip())
    return "\n".join(taken).strip() if "</svg>" in taken[-1] else start


def icon_error(svg):
    if len(svg) > MAX_ICON:
        return f"-- @icon is longer than {MAX_ICON} characters"
    try:
        root = ElementTree.fromstring(svg)
    except ElementTree.ParseError as error:
        return f"-- @icon is not an SVG: {error}"
    names = {element.tag.rpartition("}")[2] for element in root.iter()}
    if root.tag.rpartition("}")[2] != "svg" or names - DRAWN:
        return f"-- @icon has what the app cannot draw: {', '.join(sorted(names - DRAWN)) or root.tag}"
    return None


def errors_of(path, values, base):
    known = dict(values)
    if not FILE.fullmatch(path.name):
        yield "the file name can only have a-z, 0-9 and _"
    for word in NEEDED:
        if not known.get(word):
            yield f"-- @{word} is missing"
        if len(known.get(word, "")) > 200 and word != "access":
            yield f"-- @{word} is longer than 200 characters"
    problem = icon_error(known["icon"]) if "icon" in known else None
    if problem:
        yield problem
    if not known.get("api", "1").isdigit():
        yield "-- @api is not a number"
    for access in (value for word, value in values if word == "access"):
        for word in re.split(r"[\s,]+", access):
            if word and not ACCESS.fullmatch(word):
                yield f"the access {word} is not accepted here"
    syntax = subprocess.run(["luac5.2", "-p", str(path)], capture_output=True, text=True)
    if syntax.returncode:
        yield syntax.stderr.strip()
    old = base / "plugins" / path.name if base else None
    if not old or not old.exists() or old.read_bytes() == path.read_bytes():
        return
    if dict(header(old.read_bytes())).get("version") == known.get("version"):
        yield "the code changed, change -- @version too"


def main():
    options = argparse.ArgumentParser()
    options.add_argument("--base", type=pathlib.Path)
    options.add_argument("--index", metavar="COMMIT")
    options = options.parse_args()

    plugins, problems = [], []
    for path in sorted(PLUGINS.iterdir()):
        code = path.read_bytes()
        values = header(code)
        problems += [f"{path.name}: {error}" for error in errors_of(path, values, options.base)]
        known = dict(values)
        plugins.append({
            "file": path.name,
            "name": known.get("name", ""),
            "description": known.get("description", ""),
            "author": known.get("author", ""),
            "version": known.get("version", ""),
            "api": int(known["api"]) if known.get("api", "").isdigit() else 1,
            "icon": known.get("icon", ""),
            "sha256": hashlib.sha256(code).hexdigest(),
        })
    names = [plugin["name"] for plugin in plugins]
    problems += [f"{name}: two plugins have this name" for name in sorted(set(names)) if names.count(name) > 1]
    if problems:
        sys.exit("\n".join(problems))
    if options.index:
        print(json.dumps({"commit": options.index, "plugins": plugins}, ensure_ascii=False, indent=1))
        return
    print(f"{len(plugins)} plugins are fine")


main()
