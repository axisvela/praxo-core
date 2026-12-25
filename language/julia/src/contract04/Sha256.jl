const _SHA256_K = UInt32[
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
]

function _rotr32(value::UInt32, shift::Int)
    (value >> shift) | (value << (32 - shift))
end

function sha256_hex(data::AbstractVector{UInt8})
    bytes = collect(UInt8, data)
    bit_length = UInt64(length(bytes)) * UInt64(8)
    push!(bytes, 0x80)
    while length(bytes) % 64 != 56
        push!(bytes, 0x00)
    end
    for shift in 56:-8:0
        push!(bytes, UInt8((bit_length >> shift) & 0xff))
    end
    h = UInt32[
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
        0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
    ]
    w = Vector{UInt32}(undef, 64)
    for offset in 1:64:length(bytes)
        for index in 1:16
            base = offset + (index - 1) * 4
            w[index] = (UInt32(bytes[base]) << 24) |
                       (UInt32(bytes[base + 1]) << 16) |
                       (UInt32(bytes[base + 2]) << 8) |
                       UInt32(bytes[base + 3])
        end
        for index in 17:64
            s0 = _rotr32(w[index - 15], 7) ⊻ _rotr32(w[index - 15], 18) ⊻
                 (w[index - 15] >> 3)
            s1 = _rotr32(w[index - 2], 17) ⊻ _rotr32(w[index - 2], 19) ⊻
                 (w[index - 2] >> 10)
            w[index] = w[index - 16] + s0 + w[index - 7] + s1
        end
        a, b, c, d, e, f, g, hh = h[1], h[2], h[3], h[4], h[5], h[6], h[7], h[8]
        for index in 1:64
            s1 = _rotr32(e, 6) ⊻ _rotr32(e, 11) ⊻ _rotr32(e, 25)
            ch = (e & f) ⊻ ((~e) & g)
            temp1 = hh + s1 + ch + _SHA256_K[index] + w[index]
            s0 = _rotr32(a, 2) ⊻ _rotr32(a, 13) ⊻ _rotr32(a, 22)
            maj = (a & b) ⊻ (a & c) ⊻ (b & c)
            temp2 = s0 + maj
            hh = g
            g = f
            f = e
            e = d + temp1
            d = c
            c = b
            b = a
            a = temp1 + temp2
        end
        h[1] += a
        h[2] += b
        h[3] += c
        h[4] += d
        h[5] += e
        h[6] += f
        h[7] += g
        h[8] += hh
    end
    join(lpad(string(value; base=16), 8, '0') for value in h)
end
