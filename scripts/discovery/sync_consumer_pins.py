import argparse
from pathlib import Path
import re

from scripts.checks import check_consumer_pins as pins


ROOT = Path(__file__).resolve().parents[2]


def _targets(root):
    yield "Go", "language/go/examples/consumer-go/go.mod", pins.GO_MOD
    yield "Go", "language/go/examples/consumer-go/main_test.go", pins.GO_TEST
    yield "Go", "language/go/examples/consumer-go/README.md", re.compile(
        r"installs published Core `([^`]+)`"
    )
    yield "Go", "language/go/tests/consumer/README.md", re.compile(
        r"pins Core `([^`]+)`"
    )
    for prefix in ("", "zh-CN/"):
        path = f"docs/{prefix}getting-started/consumer-go.md"
        yield "Go", path, re.compile(r"(?:published Core|已发布的 Core) `([^`]+)`")
        yield "Go", path, re.compile(r"go get github\.com/axisvela/praxo-core-go/v2@v([0-9.]+)")
    yield "Python", "language/python/examples/consumer/requirements.txt", pins.PY_REQ
    for path in (
        "language/python/examples/consumer/README.md",
        "language/python/examples/README.md",
    ):
        yield "Python", path, pins.PY_README
    yield "Python", "language/python/examples/consumer/test_starter.py", pins.PY_TEST
    yield "Python", "language/python/examples/consumer/test_starter.py", re.compile(
        r'praxo\.__version__,\s*"([^"]+)"'
    )
    yield "TypeScript", "language/typescript/examples/consumer/package.json", re.compile(
        r'"@axisvela/praxo-core":\s*"([^"]+)"'
    )
    for path in (
        "language/typescript/examples/consumer/README.md",
        "language/typescript/examples/README.md",
    ):
        yield "TypeScript", path, pins.TS_README
    yield "TypeScript", "language/typescript/examples/consumer/test_starter.test.js", pins.TS_TEST
    yield "Ruby", "language/ruby/examples/consumer/Gemfile", pins.RUBY_GEM
    yield "Ruby", "language/ruby/examples/consumer/test_starter.rb", re.compile(
        r"Gem\.loaded_specs\.fetch\('praxo-core'\)\.version\.to_s == '([^']+)'"
    )
    yield "Ruby", "language/ruby/examples/consumer/README.md", re.compile(
        r"installs published `praxo-core` `([^`]+)`"
    )
    yield "PHP", "language/php/examples/README.md", re.compile(
        r"axisvela/praxo-core:([0-9.]+)"
    )
    yield "PHP", "language/php/examples/consumer/README.md", re.compile(
        r"installs published `axisvela/praxo-core` `([^`]+)`"
    )
    yield "PHP", "language/php/examples/consumer/README.md", re.compile(
        r"current Packagist release is `([^`]+)`"
    )
    yield "PHP", "language/php/examples/consumer/composer.json", re.compile(
        r'"axisvela/praxo-core":\s*"([^"]+)"'
    )
    yield "Elixir", "language/elixir/examples/consumer/mix.exs", pins.ELIXIR_DEP
    yield "Lua", "language/lua/examples/consumer/README.md", pins.LUA_README
    for language, directory, manifest, pattern, readme in (
        ("C#", "csharp", "*.csproj", pins.CS_PACKAGE, pins.CS_README),
        ("Rust", "rust", "Cargo.toml", pins.RUST_CARGO, pins.RUST_README),
    ):
        base = root / "language" / directory / "examples"
        for path in sorted(base.rglob(manifest)):
            yield language, path.relative_to(root).as_posix(), pattern
        for path in sorted(base.rglob("README.md")):
            yield language, path.relative_to(root).as_posix(), readme
            if language == "C#":
                yield language, path.relative_to(root).as_posix(), re.compile(
                    r"Praxo\.Core\s+--version\s+([0-9.]+)"
                )


def synchronize(root, check=False):
    versions = pins.recommended(root)
    contents = {}
    for language, relative, pattern in _targets(root):
        path = root / relative
        if language not in versions or not path.is_file():
            continue
        original = contents.get(relative, path.read_text(encoding="utf-8"))

        def replace(match):
            start = match.start(1) - match.start()
            end = match.end(1) - match.start()
            return match.group()[:start] + versions[language] + match.group()[end:]

        contents[relative] = pattern.sub(replace, original)
    changed = []
    for relative, content in contents.items():
        path = root / relative
        if content == path.read_text(encoding="utf-8"):
            continue
        changed.append(relative)
        if not check:
            path.write_text(content, encoding="utf-8", newline="\n")
    return sorted(changed)


def main(argv=None, root=ROOT):
    parser = argparse.ArgumentParser(description="Synchronize consumer pins from the package map; lockfiles still require package-manager verification.")
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args(argv)
    changed = synchronize(root, check=args.check)
    for path in changed:
        print(("stale: " if args.check else "updated: ") + path)
    return int(args.check and bool(changed))


if __name__ == "__main__":
    raise SystemExit(main())
