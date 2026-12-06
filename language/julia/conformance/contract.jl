const PRAXO_CONTRACT_VERSION = "0.3.0"

function contract_vectors(root)
    spec = joinpath(root, "spec")
    catalog = JSON.parse(read(joinpath(spec, "contract-versions.json"), String))
    get(catalog, "schema", 0) == 1 || error("unsupported contract catalog schema")
    versions = get(catalog, "versions", nothing)
    versions isa Dict || error("missing contract versions")
    active = strip(read(joinpath(spec, "SPEC_VERSION"), String))
    selected = sort([String(key) for (key, entry) in versions
                     if entry isa Dict && get(entry, "status", "") == "active"])
    selected == [active] || error("contract catalog does not match SPEC_VERSION")
    entry = get(versions, PRAXO_CONTRACT_VERSION, nothing)
    entry isa Dict && get(entry, "status", "") in ("active", "supported") ||
        error("SDK contract is not active or supported")
    directory = get(entry, "vectors", "")
    directory isa AbstractString && !isempty(directory) ||
        error("missing contract vector directory")
    base = realpath(spec)
    vectors = realpath(joinpath(base, directory))
    (vectors == base || startswith(vectors, base * Base.Filesystem.path_separator)) ||
        error("invalid contract vector directory")
    isdir(vectors) || error("invalid contract vector directory")
    return vectors
end
