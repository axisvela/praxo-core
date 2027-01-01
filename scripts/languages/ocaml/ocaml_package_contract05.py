CORRELATION_MODULES = [
    "praxo_correlation_types", "praxo_correlation_state",
    "praxo_correlation_propagation", "praxo_correlation_mapping",
    "praxo_correlation",
]
SPEC05_TEST_MODULES = [
    "praxo_spec05_support", "praxo_spec05_cor", "praxo_spec05_correlation",
]


def stage_contract05(root, sdk, copy, package_input, files):
    for module in CORRELATION_MODULES:
        for suffix in (".ml", ".mli"):
            source = sdk / "src" / (module + suffix)
            if suffix == ".ml" or source.is_file():
                copy(source, "src/" + source.name)
    for module in SPEC05_TEST_MODULES + ["praxo_lifecycle"]:
        copy(sdk / "tests" / (module + ".ml"), "tests/" + module + ".ml")
    for suffix in (".ml", ".mli"):
        copy(sdk / "src/adapters" / ("praxo_otlp" + suffix),
             "src/adapters/praxo_otlp" + suffix)
    components = root / "spec/contract-0.5.0"
    if not components.is_dir():
        raise ValueError(f"Missing shared contract directory: {components}")
    for path in sorted(components.rglob("*")):
        if package_input(path):
            copy(path, "tests/spec/contract-0.5.0/" + path.relative_to(components).as_posix())
    files["src/adapters/dune"] = b"""(library
 (name praxo_otlp)
 (public_name praxo-core.otlp)
 (wrapped false)
 (modules praxo_otlp)
 (libraries praxo-core unix))
"""


def contract05_tests():
    return b"""
(test
 (name praxo_spec05_correlation)
 (flags (:standard -g -I src/.praxo_core.objs/byte))
 (modes byte)
 (link_flags (:standard -custom -g))
 (modules praxo_spec05_support praxo_spec05_cor praxo_spec05_correlation)
 (libraries praxo-core unix)
 (deps (source_tree spec))
 (action (setenv PRAXO_SPEC_ROOT spec (run %{test}))))

(test
 (name praxo_lifecycle)
 (flags (:standard -g -I src/.praxo_core.objs/byte))
 (modes byte)
 (link_flags (:standard -custom -g))
 (modules praxo_lifecycle)
 (libraries praxo-core praxo-core.otlp unix))
"""
