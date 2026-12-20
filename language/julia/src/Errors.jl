module Errors

export PraxoError

struct PraxoError <: Exception
    code::String
    message::String
    secondary_errors::Vector{Any}
end

PraxoError(code::String, message::String) =
    PraxoError(code, message, Any[])

Base.showerror(io::IO, error::PraxoError) = print(io, error.message)

end
