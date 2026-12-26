       >>source format free
identification division.
program-id. praxo-contract04-sha256 recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
01 ws-in-len binary-double.
01 ws-total binary-double.
01 ws-pos binary-double.
01 ws-i binary-double.
01 ws-j binary-double.
01 ws-k binary-double.
01 ws-hi8 binary-double.
01 ws-byte binary-double.
01 ws-k-hex.
   05 filler pic x(8) value "428a2f98".
   05 filler pic x(8) value "71374491".
   05 filler pic x(8) value "b5c0fbcf".
   05 filler pic x(8) value "e9b5dba5".
   05 filler pic x(8) value "3956c25b".
   05 filler pic x(8) value "59f111f1".
   05 filler pic x(8) value "923f82a4".
   05 filler pic x(8) value "ab1c5ed5".
   05 filler pic x(8) value "d807aa98".
   05 filler pic x(8) value "12835b01".
   05 filler pic x(8) value "243185be".
   05 filler pic x(8) value "550c7dc3".
   05 filler pic x(8) value "72be5d74".
   05 filler pic x(8) value "80deb1fe".
   05 filler pic x(8) value "9bdc06a7".
   05 filler pic x(8) value "c19bf174".
   05 filler pic x(8) value "e49b69c1".
   05 filler pic x(8) value "efbe4786".
   05 filler pic x(8) value "0fc19dc6".
   05 filler pic x(8) value "240ca1cc".
   05 filler pic x(8) value "2de92c6f".
   05 filler pic x(8) value "4a7484aa".
   05 filler pic x(8) value "5cb0a9dc".
   05 filler pic x(8) value "76f988da".
   05 filler pic x(8) value "983e5152".
   05 filler pic x(8) value "a831c66d".
   05 filler pic x(8) value "b00327c8".
   05 filler pic x(8) value "bf597fc7".
   05 filler pic x(8) value "c6e00bf3".
   05 filler pic x(8) value "d5a79147".
   05 filler pic x(8) value "06ca6351".
   05 filler pic x(8) value "14292967".
   05 filler pic x(8) value "27b70a85".
   05 filler pic x(8) value "2e1b2138".
   05 filler pic x(8) value "4d2c6dfc".
   05 filler pic x(8) value "53380d13".
   05 filler pic x(8) value "650a7354".
   05 filler pic x(8) value "766a0abb".
   05 filler pic x(8) value "81c2c92e".
   05 filler pic x(8) value "92722c85".
   05 filler pic x(8) value "a2bfe8a1".
   05 filler pic x(8) value "a81a664b".
   05 filler pic x(8) value "c24b8b70".
   05 filler pic x(8) value "c76c51a3".
   05 filler pic x(8) value "d192e819".
   05 filler pic x(8) value "d6990624".
   05 filler pic x(8) value "f40e3585".
   05 filler pic x(8) value "106aa070".
   05 filler pic x(8) value "19a4c116".
   05 filler pic x(8) value "1e376c08".
   05 filler pic x(8) value "2748774c".
   05 filler pic x(8) value "34b0bcb5".
   05 filler pic x(8) value "391c0cb3".
   05 filler pic x(8) value "4ed8aa4a".
   05 filler pic x(8) value "5b9cca4f".
   05 filler pic x(8) value "682e6ff3".
   05 filler pic x(8) value "748f82ee".
   05 filler pic x(8) value "78a5636f".
   05 filler pic x(8) value "84c87814".
   05 filler pic x(8) value "8cc70208".
   05 filler pic x(8) value "90befffa".
   05 filler pic x(8) value "a4506ceb".
   05 filler pic x(8) value "bef9a3f7".
   05 filler pic x(8) value "c67178f2".
01 ws-k-t redefines ws-k-hex occurs 64 times.
   05 ws-k-word pic x(8).
01 ws-h-hex.
   05 filler pic x(8) value "6a09e667".
   05 filler pic x(8) value "bb67ae85".
   05 filler pic x(8) value "3c6ef372".
   05 filler pic x(8) value "a54ff53a".
   05 filler pic x(8) value "510e527f".
   05 filler pic x(8) value "9b05688c".
   05 filler pic x(8) value "1f83d9ab".
   05 filler pic x(8) value "5be0cd19".
01 ws-h-t redefines ws-h-hex occurs 8 times.
   05 ws-h-word pic x(8).
01 ws-hex-buf pic x(8).
01 ws-ktab occurs 64 times binary-double.
01 ws-h occurs 8 times binary-double.
01 ws-w occurs 64 times binary-double.
01 ws-msg pic x(33024).
01 ws-word binary-double.
01 ws-s0 binary-double.
01 ws-s1 binary-double.
01 ws-t1 binary-double.
01 ws-t2 binary-double.
01 ws-a binary-double.
01 ws-b binary-double.
01 ws-c binary-double.
01 ws-d binary-double.
01 ws-e binary-double.
01 ws-f binary-double.
01 ws-g binary-double.
01 ws-hh binary-double.
01 ws-xa binary-double.
01 ws-xb binary-double.
01 ws-xout binary-double.
01 ws-xp binary-double.
01 ws-xa-in binary-double.
01 ws-xb-in binary-double.
01 ws-rin binary-double.
01 ws-rn binary-double.
01 ws-rhi binary-double.
01 ws-rout binary-double.
01 ws-pow2 occurs 33 times binary-double.
01 ws-bitlen binary-double.
01 ws-hex-out pic x(64) value "0123456789abcdef".
01 ws-block-start binary-double.
01 ws-b0 binary-double.
01 ws-b1 binary-double.
01 ws-b2 binary-double.
01 ws-b3 binary-double.
01 ws-h-tmp binary-double.
01 ws-hex-c pic x.
01 ws-ch1 binary-double.
01 ws-ch2 binary-double.
01 ws-bita binary-double.
01 ws-bitb binary-double.
01 ws-bitc binary-double.
linkage section.
copy "contract04-sha256.cpy".
procedure division using px-c04-sha-request px-c04-sha-response.
    perform init-pow2
    perform init-constants
    compute ws-in-len = px-c04-sha-in-len
    if ws-in-len < 0 or ws-in-len > 32768
        move spaces to px-c04-sha-hex
        goback
    end-if
    perform varying ws-j from 1 by 1 until ws-j > 33024
        move x"00" to ws-msg(ws-j:1)
    end-perform
    if ws-in-len > 0
        move px-c04-sha-in(1:ws-in-len) to ws-msg(1:ws-in-len)
    end-if
    compute ws-pos = ws-in-len + 1
    move x"80" to ws-msg(ws-pos:1)
    compute ws-total = ws-in-len + 9
    perform until mod(ws-total, 64) = 0
        add 1 to ws-total
    end-perform
    compute ws-bitlen = ws-in-len * 8
    compute ws-pos = ws-total - 7
    compute ws-byte = mod(function integer-part(ws-bitlen / 4294967296), 256)
    move function char(ws-byte + 1) to ws-msg(ws-pos + 3:1)
    compute ws-byte = mod(function integer-part(ws-bitlen / 16777216), 256)
    move function char(ws-byte + 1) to ws-msg(ws-pos + 4:1)
    compute ws-byte = mod(function integer-part(ws-bitlen / 65536), 256)
    move function char(ws-byte + 1) to ws-msg(ws-pos + 5:1)
    compute ws-byte = mod(function integer-part(ws-bitlen / 256), 256)
    move function char(ws-byte + 1) to ws-msg(ws-pos + 6:1)
    compute ws-byte = mod(ws-bitlen, 256)
    move function char(ws-byte + 1) to ws-msg(ws-pos + 7:1)

    perform process-blocks

    move spaces to px-c04-sha-hex
    perform varying ws-i from 1 by 1 until ws-i > 8
        move ws-h(ws-i) to ws-word
        compute ws-k = (ws-i - 1) * 8 + 1
        perform put-hex-word
    end-perform
    goback.

init-pow2.
    move 1 to ws-pow2(1)
    perform varying ws-i from 1 by 1 until ws-i > 32
        compute ws-pow2(ws-i + 1) = ws-pow2(ws-i) * 2
    end-perform.

hex-val-char.
    compute ws-h-tmp = function ord(ws-hex-c) - 1
    if ws-h-tmp >= 97
        compute ws-byte = ws-h-tmp - 87
    else
        compute ws-byte = ws-h-tmp - 48
    end-if.

init-constants.
    perform varying ws-i from 1 by 1 until ws-i > 64
        move ws-k-word(ws-i) to ws-hex-buf
        move 0 to ws-word
        perform varying ws-k from 0 by 1 until ws-k > 7
            move ws-hex-buf(ws-k + 1:1) to ws-hex-c
            perform hex-val-char
            compute ws-word = ws-word * 16 + ws-byte
        end-perform
        move ws-word to ws-ktab(ws-i)
    end-perform
    perform varying ws-i from 1 by 1 until ws-i > 8
        move ws-h-word(ws-i) to ws-hex-buf
        move 0 to ws-word
        perform varying ws-k from 0 by 1 until ws-k > 7
            move ws-hex-buf(ws-k + 1:1) to ws-hex-c
            perform hex-val-char
            compute ws-word = ws-word * 16 + ws-byte
        end-perform
        move ws-word to ws-h(ws-i)
    end-perform.

xor32.
    move 0 to ws-xout
    perform varying ws-xp from 0 by 1 until ws-xp > 31
        compute ws-xa = mod(function integer-part(ws-xa-in / ws-pow2(ws-xp + 1)), 2)
        compute ws-xb = mod(function integer-part(ws-xb-in / ws-pow2(ws-xp + 1)), 2)
        if ws-xa not = ws-xb
            compute ws-xout = ws-xout + ws-pow2(ws-xp + 1)
        end-if
    end-perform.

rotr32.
    compute ws-rhi = function integer-part(ws-rin / ws-pow2(ws-rn + 1))
    compute ws-rout = (ws-rin - ws-rhi * ws-pow2(ws-rn + 1)) * ws-pow2(32 - ws-rn + 1) + ws-rhi.

process-blocks.
    perform varying ws-block-start from 1 by 64 until ws-block-start >= ws-total
        perform varying ws-i from 1 by 1 until ws-i > 16
            compute ws-pos = ws-block-start + (ws-i - 1) * 4
            compute ws-b0 = function ord(ws-msg(ws-pos:1)) - 1
            compute ws-b1 = function ord(ws-msg(ws-pos + 1:1)) - 1
            compute ws-b2 = function ord(ws-msg(ws-pos + 2:1)) - 1
            compute ws-b3 = function ord(ws-msg(ws-pos + 3:1)) - 1
            compute ws-w(ws-i) = (ws-b0 * 256 + ws-b1) * 65536 + (ws-b2 * 256 + ws-b3)
        end-perform
        perform varying ws-i from 17 by 1 until ws-i > 64
            compute ws-j = ws-i - 15
            move ws-w(ws-j) to ws-rin
            move 7 to ws-rn
            perform rotr32
            move ws-rout to ws-s0
            move ws-w(ws-j) to ws-rin
            move 18 to ws-rn
            perform rotr32
            move ws-s0 to ws-xa-in
            move ws-rout to ws-xb-in
            perform xor32
            move ws-xout to ws-s0
            compute ws-xa-in = function integer-part(ws-w(ws-j) / 8)
            move ws-s0 to ws-xb-in
            perform xor32
            move ws-xout to ws-s0

            compute ws-j = ws-i - 2
            move ws-w(ws-j) to ws-rin
            move 17 to ws-rn
            perform rotr32
            move ws-rout to ws-s1
            move ws-w(ws-j) to ws-rin
            move 19 to ws-rn
            perform rotr32
            move ws-s1 to ws-xa-in
            move ws-rout to ws-xb-in
            perform xor32
            move ws-xout to ws-s1
            compute ws-xa-in = function integer-part(ws-w(ws-j) / 1024)
            move ws-s1 to ws-xb-in
            perform xor32
            move ws-xout to ws-s1

            compute ws-w(ws-i) = ws-w(ws-i - 16) + ws-s0
                + ws-w(ws-i - 7) + ws-s1
            compute ws-w(ws-i) = mod(ws-w(ws-i), 4294967296)
        end-perform

        move ws-h(1) to ws-a
        move ws-h(2) to ws-b
        move ws-h(3) to ws-c
        move ws-h(4) to ws-d
        move ws-h(5) to ws-e
        move ws-h(6) to ws-f
        move ws-h(7) to ws-g
        move ws-h(8) to ws-hh

        perform varying ws-i from 1 by 1 until ws-i > 64
            move ws-e to ws-rin
            move 6 to ws-rn
            perform rotr32
            move ws-rout to ws-s1
            move ws-e to ws-rin
            move 11 to ws-rn
            perform rotr32
            move ws-s1 to ws-xa-in
            move ws-rout to ws-xb-in
            perform xor32
            move ws-xout to ws-s1
            move ws-e to ws-rin
            move 25 to ws-rn
            perform rotr32
            move ws-s1 to ws-xa-in
            move ws-rout to ws-xb-in
            perform xor32
            move ws-xout to ws-s1

            perform choice32
            compute ws-t1 = ws-hh + ws-s1 + ws-ch1 + ws-ktab(ws-i) + ws-w(ws-i)
            compute ws-t1 = mod(ws-t1, 4294967296)

            move ws-a to ws-rin
            move 2 to ws-rn
            perform rotr32
            move ws-rout to ws-s0
            move ws-a to ws-rin
            move 13 to ws-rn
            perform rotr32
            move ws-s0 to ws-xa-in
            move ws-rout to ws-xb-in
            perform xor32
            move ws-xout to ws-s0
            move ws-a to ws-rin
            move 22 to ws-rn
            perform rotr32
            move ws-s0 to ws-xa-in
            move ws-rout to ws-xb-in
            perform xor32
            move ws-xout to ws-s0

            perform maj32
            compute ws-t2 = ws-s0 + ws-ch2
            compute ws-t2 = mod(ws-t2, 4294967296)

            move ws-g to ws-hh
            move ws-f to ws-g
            move ws-e to ws-f
            compute ws-e = ws-d + ws-t1
            compute ws-e = mod(ws-e, 4294967296)
            move ws-c to ws-d
            move ws-b to ws-c
            move ws-a to ws-b
            compute ws-a = ws-t1 + ws-t2
            compute ws-a = mod(ws-a, 4294967296)
        end-perform

        add ws-a to ws-h(1)
        compute ws-h(1) = mod(ws-h(1), 4294967296)
        add ws-b to ws-h(2)
        compute ws-h(2) = mod(ws-h(2), 4294967296)
        add ws-c to ws-h(3)
        compute ws-h(3) = mod(ws-h(3), 4294967296)
        add ws-d to ws-h(4)
        compute ws-h(4) = mod(ws-h(4), 4294967296)
        add ws-e to ws-h(5)
        compute ws-h(5) = mod(ws-h(5), 4294967296)
        add ws-f to ws-h(6)
        compute ws-h(6) = mod(ws-h(6), 4294967296)
        add ws-g to ws-h(7)
        compute ws-h(7) = mod(ws-h(7), 4294967296)
        add ws-hh to ws-h(8)
        compute ws-h(8) = mod(ws-h(8), 4294967296)
    end-perform.

choice32.
    move 0 to ws-ch1
    perform varying ws-xp from 0 by 1 until ws-xp > 31
        compute ws-bita = mod(function integer(ws-e / ws-pow2(ws-xp + 1)), 2)
        compute ws-bitb = mod(function integer(ws-f / ws-pow2(ws-xp + 1)), 2)
        compute ws-bitc = mod(function integer(ws-g / ws-pow2(ws-xp + 1)), 2)
        if (ws-bita = 1 and ws-bitb = 1) or (ws-bita = 0 and ws-bitc = 1)
            compute ws-ch1 = ws-ch1 + ws-pow2(ws-xp + 1)
        end-if
    end-perform.

maj32.
    move 0 to ws-ch2
    perform varying ws-xp from 0 by 1 until ws-xp > 31
        compute ws-bita = mod(function integer(ws-a / ws-pow2(ws-xp + 1)), 2)
        compute ws-bitb = mod(function integer(ws-b / ws-pow2(ws-xp + 1)), 2)
        compute ws-bitc = mod(function integer(ws-c / ws-pow2(ws-xp + 1)), 2)
        if (ws-bita = 1 and ws-bitb = 1) or (ws-bita = 1 and ws-bitc = 1)
            or (ws-bitb = 1 and ws-bitc = 1)
            compute ws-ch2 = ws-ch2 + ws-pow2(ws-xp + 1)
        end-if
    end-perform.

put-hex-word.
    compute ws-hi8 = function integer-part(ws-word / 268435456)
    move ws-hex-out(ws-hi8 + 1:1) to px-c04-sha-hex(ws-k:1)
    compute ws-j = mod(ws-word, 268435456)
    compute ws-hi8 = function integer-part(ws-j / 16777216)
    compute ws-j = ws-k + 1
    move ws-hex-out(ws-hi8 + 1:1) to px-c04-sha-hex(ws-j:1)
    compute ws-j = mod(ws-word, 16777216)
    compute ws-hi8 = function integer-part(ws-j / 1048576)
    move ws-hex-out(ws-hi8 + 1:1) to px-c04-sha-hex(ws-k + 2:1)
    compute ws-j = mod(ws-word, 1048576)
    compute ws-hi8 = function integer-part(ws-j / 65536)
    move ws-hex-out(ws-hi8 + 1:1) to px-c04-sha-hex(ws-k + 3:1)
    compute ws-j = mod(ws-word, 65536)
    compute ws-hi8 = function integer-part(ws-j / 4096)
    move ws-hex-out(ws-hi8 + 1:1) to px-c04-sha-hex(ws-k + 4:1)
    compute ws-j = mod(ws-word, 4096)
    compute ws-hi8 = function integer-part(ws-j / 256)
    move ws-hex-out(ws-hi8 + 1:1) to px-c04-sha-hex(ws-k + 5:1)
    compute ws-j = mod(ws-word, 256)
    compute ws-hi8 = function integer-part(ws-j / 16)
    move ws-hex-out(ws-hi8 + 1:1) to px-c04-sha-hex(ws-k + 6:1)
    compute ws-j = mod(ws-word, 16)
    move ws-hex-out(ws-j + 1:1) to px-c04-sha-hex(ws-k + 7:1).

end program praxo-contract04-sha256.
