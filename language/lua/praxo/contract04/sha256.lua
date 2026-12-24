local M = {}

local K = {
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
}

local MASK = 0xffffffff

local function ror(x, n)
  return ((x >> n) | (x << (32 - n))) & MASK
end

local function compress(state, block)
  local w = {}
  for index = 1, 16 do
    local offset = (index - 1) * 4 + 1
    local b1, b2, b3, b4 = block:byte(offset, offset + 3)
    w[index] = b1 * 16777216 + b2 * 65536 + b3 * 256 + b4
  end
  for index = 17, 64 do
    local x = w[index - 15]
    local y = w[index - 2]
    local s0 = ror(x, 7) ~ ror(x, 18) ~ (x >> 3)
    local s1 = ror(y, 17) ~ ror(y, 19) ~ (y >> 10)
    w[index] = (w[index - 16] + s0 + w[index - 7] + s1) & MASK
  end
  local a, b, c, d, e, f, g, h =
    state[1], state[2], state[3], state[4], state[5], state[6], state[7], state[8]
  for index = 1, 64 do
    local s1 = ror(e, 6) ~ ror(e, 11) ~ ror(e, 25)
    local ch = (e & f) ~ ((~e) & g)
    local temp1 = (h + s1 + ch + K[index] + w[index]) & MASK
    local s0 = ror(a, 2) ~ ror(a, 13) ~ ror(a, 22)
    local maj = (a & b) ~ (a & c) ~ (b & c)
    local temp2 = (s0 + maj) & MASK
    h, g, f, e, d, c, b, a = g, f, e, (d + temp1) & MASK, c, b, a, (temp1 + temp2) & MASK
  end
  state[1] = (state[1] + a) & MASK
  state[2] = (state[2] + b) & MASK
  state[3] = (state[3] + c) & MASK
  state[4] = (state[4] + d) & MASK
  state[5] = (state[5] + e) & MASK
  state[6] = (state[6] + f) & MASK
  state[7] = (state[7] + g) & MASK
  state[8] = (state[8] + h) & MASK
end

function M.hex(data)
  if type(data) ~= "string" then error("sha256 expects a string") end
  local state = {
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
    0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
  }
  local length = #data
  local full_blocks = math.floor(length / 64)
  for index = 0, full_blocks - 1 do
    local start = index * 64 + 1
    compress(state, data:sub(start, start + 63))
  end
  local tail = data:sub(full_blocks * 64 + 1) .. "\128"
  local pad_len = (56 - (#tail % 64)) % 64
  tail = tail .. string.rep("\0", pad_len)
  local bit_length = length * 8
  local low32 = bit_length & MASK
  local high32 = math.floor(bit_length / 4294967296) & MASK
  tail = tail .. string.char(
    (high32 >> 24) & 255, (high32 >> 16) & 255, (high32 >> 8) & 255, high32 & 255,
    (low32 >> 24) & 255, (low32 >> 16) & 255, (low32 >> 8) & 255, low32 & 255
  )
  for start = 1, #tail, 64 do
    compress(state, tail:sub(start, start + 63))
  end
  return string.format("%08x%08x%08x%08x%08x%08x%08x%08x",
    state[1], state[2], state[3], state[4], state[5], state[6], state[7], state[8])
end

return M
