using Pkg

length(ARGS) == 1 || error("usage: verify_consumer.jl /absolute/standalone/package")
package = realpath(ARGS[1])
isfile(joinpath(package, "Project.toml")) || error("missing standalone Project.toml")

mktempdir() do consumer
    cd(consumer) do
        Pkg.activate(consumer)
        Pkg.develop(path=package)
        Pkg.test("PraxoCore"; julia_args=["--startup-file=no", "--compiled-modules=no", "--pkgimages=no"])
        expected = realpath(joinpath(package, "src", "PraxoCore.jl"))
        readme = read(joinpath(package, "README.md"), String)
        blocks = [String(m.captures[1]) for m in eachmatch(r"```julia\n(.*?)```"s, readme)]
        length(blocks) == 2 || error("review standalone README quickstart blocks")
        quickstart = joinpath(consumer, "standalone-quickstart.jl")
        write(quickstart, blocks[2] * "\n@assert realpath(pathof(PraxoCore)) == " * repr(expected) * "\n")
        run(`$(Base.julia_cmd()) --startup-file=no --compiled-modules=no --pkgimages=no --project=$consumer $quickstart`)
    end
end
