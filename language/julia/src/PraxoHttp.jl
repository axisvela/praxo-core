module PraxoHttp

using Downloads

const RESPONSE_LIMIT = 16 * 1024 * 1024
const STREAM_LIMIT = 64 * 1024 * 1024

const REDIRECT_REFUSING_DOWNLOADER = let
    downloader = Downloads.Downloader(grace = 0)
    downloader.easy_hook = (easy, _info) -> Downloads.Curl.setopt(
        easy, Downloads.Curl.CURLOPT_FOLLOWLOCATION, false)
    downloader
end

mutable struct BoundedOutput <: IO
    buffer::IOBuffer
    limit::Int
    written::Int
end

BoundedOutput(limit::Integer) = BoundedOutput(IOBuffer(), Int(limit), 0)

function Base.unsafe_write(output::BoundedOutput, pointer::Ptr{UInt8}, count::UInt)
    if count > output.limit - output.written
        throw(ErrorException("provider response exceeds size limit"))
    end
    written = Base.unsafe_write(output.buffer, pointer, count)
    output.written += Int(written)
    return written
end

function post(url::AbstractString, body::AbstractString,
              headers::Dict{String,String}; timeout::Real = 60,
              limit::Integer = RESPONSE_LIMIT)
    output = BoundedOutput(limit)
    try
        response = Downloads.request(
            url;
            method = "POST",
            headers = headers,
            input = IOBuffer(codeunits(body)),
            output = output,
            timeout = timeout,
            throw = false,
            downloader = REDIRECT_REFUSING_DOWNLOADER,
        )
        return (status = Int(response.status), body = String(take!(output.buffer)))
    catch
        return nothing
    end
end

end
