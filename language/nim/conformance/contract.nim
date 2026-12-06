import std/algorithm
import std/json
import std/os
import std/strutils

const praxoSpecVersion* = "0.3.0"

proc contractVectors*(root = "."): string =
  let spec = root / "spec"
  let catalog = parseFile(spec / "contract-versions.json")
  if catalog["schema"].getInt != 1:
    raise newException(ValueError, "unsupported contract catalog schema")
  let versions = catalog["versions"]
  if versions.kind != JObject:
    raise newException(ValueError, "missing contract versions")
  let active = readFile(spec / "SPEC_VERSION").strip()
  var selected: seq[string]
  for key, entry in versions:
    if entry.kind == JObject and entry.hasKey("status") and entry["status"].getStr == "active":
      selected.add(key)
  selected.sort()
  if selected.len != 1 or selected[0] != active:
    raise newException(ValueError, "contract catalog does not match SPEC_VERSION")
  if not versions.hasKey(praxoSpecVersion):
    raise newException(ValueError, "SDK contract is not active or supported")
  let entry = versions[praxoSpecVersion]
  if entry.kind != JObject or not entry.hasKey("status"):
    raise newException(ValueError, "SDK contract is not active or supported")
  let status = entry["status"].getStr
  if status notin ["active", "supported"]:
    raise newException(ValueError, "SDK contract is not active or supported")
  let directory = entry["vectors"].getStr
  if directory.len == 0 or directory[0] in {'/', '\\'} or ".." in directory:
    raise newException(ValueError, "invalid contract vector directory")
  let vectors = spec / directory
  if not dirExists(vectors) or not fileExists(vectors / "toolcall.json"):
    raise newException(ValueError, "invalid contract vector directory")
  vectors
