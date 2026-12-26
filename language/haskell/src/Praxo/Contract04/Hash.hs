module Praxo.Contract04.Hash
  ( sha256HexBytes
  , sha256HexText
  ) where

import Data.Bits (complement, rotateR, shiftR, xor, (.&.))
import qualified Data.ByteString as BS
import Data.Word (Word32, Word64, Word8)
import Numeric (showHex)

sha256HexBytes :: BS.ByteString -> String
sha256HexBytes input = concatMap wordHex finalState
  where
    finalState = foldl compress initialHash (chunks (pad input))
    wordHex word = let raw = showHex word "" in replicate (8 - length raw) '0' ++ raw

sha256HexText :: String -> String
sha256HexText = sha256HexBytes . BS.pack . map (fromIntegral . fromEnum)

pad :: BS.ByteString -> BS.ByteString
pad input =
    let bitLength = fromIntegral (BS.length input) * 8 :: Word64
        zeroCount = (56 - (BS.length input + 1) `mod` 64) `mod` 64
        lengthBytes = BS.pack [fromIntegral (bitLength `div` (256 ^ shift)) | shift <- [7, 6 .. 0]]
    in BS.concat [input, BS.singleton 0x80, BS.replicate zeroCount 0, lengthBytes]

chunks :: BS.ByteString -> [[Word32]]
chunks bytes
    | BS.null bytes = []
    | otherwise = toWords (BS.take 64 bytes) : chunks (BS.drop 64 bytes)

toWords :: BS.ByteString -> [Word32]
toWords block = go 0
  where
    go offset
        | offset >= 64 = []
        | otherwise = wordAt offset : go (offset + 4)
    wordAt offset =
        (fromIntegral (BS.index block offset) `shiftL32` 24)
        + (fromIntegral (BS.index block (offset + 1)) `shiftL32` 16)
        + (fromIntegral (BS.index block (offset + 2)) `shiftL32` 8)
        + fromIntegral (BS.index block (offset + 3))
    shiftL32 value amount = value * (2 ^ amount)

initialHash :: [Word32]
initialHash =
    [ 0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a
    , 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
    ]

constants :: [Word32]
constants =
    [ 0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5
    , 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174
    , 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da
    , 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967
    , 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85
    , 0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070
    , 0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3
    , 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
    ]

compress :: [Word32] -> [Word32] -> [Word32]
compress state block =
    let schedule = expand block
        [a, b, c, d, e, f, g, h] = foldl (roundStep schedule) state [0 .. 63]
    in zipWith (+) state [a, b, c, d, e, f, g, h]

expand :: [Word32] -> [Word32]
expand block = go 16 block
  where
    get values index = values !! index
    go index values
        | index >= 64 = take 64 values
        | otherwise =
            let word = small1 (get values (index - 2))
                    + get values (index - 7)
                    + small0 (get values (index - 15))
                    + get values (index - 16)
            in go (index + 1) (values ++ [word])

roundStep :: [Word32] -> [Word32] -> Int -> [Word32]
roundStep schedule [a, b, c, d, e, f, g, h] index =
    let t1 = h + big1 e + ch e f g + (constants !! index) + (schedule !! index)
        t2 = big0 a + maj a b c
    in [t1 + t2, a, b, c, d + t1, e, f, g]
roundStep _ state _ = state

small0 :: Word32 -> Word32
small0 x = rotateR x 7 `xor` rotateR x 18 `xor` shiftR x 3

small1 :: Word32 -> Word32
small1 x = rotateR x 17 `xor` rotateR x 19 `xor` shiftR x 10

big0 :: Word32 -> Word32
big0 x = rotateR x 2 `xor` rotateR x 13 `xor` rotateR x 22

big1 :: Word32 -> Word32
big1 x = rotateR x 6 `xor` rotateR x 11 `xor` rotateR x 25

ch :: Word32 -> Word32 -> Word32 -> Word32
ch x y z = (x .&. y) `xor` (complement x .&. z)

maj :: Word32 -> Word32 -> Word32 -> Word32
maj x y z = (x .&. y) `xor` (x .&. z) `xor` (y .&. z)
