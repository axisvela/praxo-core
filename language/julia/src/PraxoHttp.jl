module PraxoHttp

using Downloads

function post(url::AbstractString, body::AbstractString,
              headers::Dict{String,String}; timeout::Real = 60)
    output = IOBuffer()
    try
        response = Downloads.request(
            url;
            method = "POST",
            headers = headers,
            input = IOBuffer(codeunits(body)),
            output = output,
            timeout = timeout,
            throw = false,
        )
        return (status = Int(response.status), body = String(take!(output)))
    catch
        return nothing
    end
end

end
