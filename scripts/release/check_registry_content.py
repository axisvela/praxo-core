import argparse
import io
import json
import os
from pathlib import Path
import re
import urllib.error
import urllib.request
import xml.etree.ElementTree as ElementTree
import zipfile


def nuspec_version(data):
    try:
        root = ElementTree.fromstring(data)
    except ElementTree.ParseError:
        return None
    for element in root.iter():
        if element.tag.rsplit("}", 1)[-1] == "version" and element.text:
            return element.text.strip()
    return None


def fetch(url):
    try:
        with urllib.request.urlopen(url, timeout=60) as response:
            return response.read()
    except urllib.error.HTTPError as error:
        if error.code != 404:
            raise
        error.close()
        return None


def check(kind, name, version, local):
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+(?:-1)?", version):
        raise ValueError("expected exact release version")
    if kind == "lua":
        remote = fetch(f"https://luarocks.org/manifests/hanhhuiwen/{name}-{version}.rockspec")
        if remote is not None and remote.replace(b"\r\n", b"\n") != local.read_bytes().replace(b"\r\n", b"\n"):
            raise ValueError("published rockspec differs from validated artifact")
    elif kind == "cocoapods":
        remote = fetch(f"https://trunk.cocoapods.org/api/v1/pods/{name}/specs/{version}")
        if remote is not None and json.loads(remote) != json.loads(local.read_bytes()):
            raise ValueError("published podspec differs from validated spec")
    else:
        remote = fetch(f"https://www.powershellgallery.com/api/v2/package/{name}/{version}")
        if remote is not None:
            expected = {path.relative_to(local).as_posix(): path.read_bytes()
                        for path in local.rglob("*") if path.is_file()}
            if not expected:
                raise ValueError("empty module payload")
            with zipfile.ZipFile(io.BytesIO(remote)) as archive:
                actual = {entry.filename: archive.read(entry) for entry in archive.infolist()
                          if not entry.is_dir()}
            manifest = actual.get(name + ".nuspec")
            if manifest is not None:
                published_version = nuspec_version(manifest)
                if published_version is not None and published_version != version:
                    return False
            for path, data in expected.items():
                if actual.pop(path, None) != data:
                    raise ValueError("published module differs from validated payload: " + path)
            for path in actual:
                if not (path in {"[Content_Types].xml", "_rels/.rels", "PSGetModuleInfo.xml"}
                        or path == name + ".nuspec" or path.startswith("package/services/metadata/")):
                    raise ValueError("unexpected published module file: " + path)
    return remote is not None


def main(argv=None):
    parser = argparse.ArgumentParser(description="Skip only exact published release content")
    parser.add_argument("kind", choices=("lua", "powershell", "cocoapods"))
    parser.add_argument("name")
    parser.add_argument("version")
    parser.add_argument("local", type=Path)
    args = parser.parse_args(argv)
    published = check(args.kind, args.name, args.version, args.local)
    with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as output:
        output.write(f"already_published={str(published).lower()}\n")
    print("Exact published content matches" if published else "Exact version is not published (HTTP 404)")


if __name__ == "__main__":
    main()
