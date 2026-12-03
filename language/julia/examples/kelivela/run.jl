using Pkg

Pkg.activate(; temp=true)
Pkg.develop(path=joinpath(@__DIR__, "..", ".."))
Pkg.develop(path=joinpath(@__DIR__, "..", "..", "..", "..", "kelivela-open", "sdk", "julia"))
Pkg.add("JSON")
include(joinpath(@__DIR__, "main.jl"))
