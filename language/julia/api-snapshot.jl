using PraxoCore

root = normpath(joinpath(@__DIR__, "..", ".."))
include(joinpath(@__DIR__, "conformance", "contract.jl"))

function version_of(path)
    for line in eachline(path)
        match(r"^version\s*=\s*\"([^\"]+)\"", line) !== nothing &&
            return match(r"^version\s*=\s*\"([^\"]+)\"", line).captures[1]
    end
    error("version not found in $(path)")
end

function exported_names(module_, self)
    sort!(
        String[
            String(name) for name in names(module_)
            if String(name) != self
        ],
    )
end

function snapshot()
    version = version_of(joinpath(@__DIR__, "Project.toml"))
    spec = PRAXO_CONTRACT_VERSION
    candidate = getfield(PraxoCore, :Candidate)
    contract = getfield(PraxoCore, :Contract04)
    root_names = exported_names(PraxoCore, "PraxoCore")
    candidate_names = sort!(String["Candidate." * name
                                   for name in exported_names(candidate, "Candidate")])
    contract_names = sort!(String["Contract04." * name
                                  for name in exported_names(contract, "Contract04")])
    names = sort!(vcat(root_names, candidate_names, contract_names))
    join(
        vcat(
            "# PRAXO-CORE Julia API $(version)",
            "# SPEC_VERSION $(spec)",
            "",
            names,
            "",
        ),
        "\n",
    )
end

function candidate_snapshot()
    candidate = getfield(PraxoCore, :Candidate)
    join(
        vcat(
            "# PRAXO-CORE Julia Candidate API $(candidate.VERSION)",
            "# TARGET_SPEC_VERSION $(candidate.TARGET_SPEC_VERSION)",
            "",
            exported_names(candidate, "Candidate"),
            "",
        ),
        "\n",
    )
end

const check = "--check" in ARGS
const candidate_mode = "--candidate" in ARGS
const candidate = getfield(PraxoCore, :Candidate)
const version = candidate_mode ? candidate.VERSION :
    version_of(joinpath(@__DIR__, "Project.toml"))
const target = candidate_mode ?
    joinpath(@__DIR__, "api", "candidate-$(version).txt") :
    joinpath(@__DIR__, "api", "$(version).txt")
const content = candidate_mode ? candidate_snapshot() : snapshot()
normalize_lines(text) = replace(text, "\r\n" => "\n")

if check
    if !isfile(target)
        println(stderr, "missing snapshot: $(target)")
        exit(1)
    end
    if normalize_lines(read(target, String)) != normalize_lines(content)
        println(stderr, "snapshot is stale: $(target)")
        exit(1)
    end
    println("snapshot is current: $(target)")
else
    mkpath(dirname(target))
    write(target, content)
    println("wrote $(target)")
end
