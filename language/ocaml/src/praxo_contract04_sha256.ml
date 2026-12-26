let k = [|
  0x428a2f98L; 0x71374491L; 0xb5c0fbcfL; 0xe9b5dba5L; 0x3956c25bL; 0x59f111f1L; 0x923f82a4L; 0xab1c5ed5L;
  0xd807aa98L; 0x12835b01L; 0x243185beL; 0x550c7dc3L; 0x72be5d74L; 0x80deb1feL; 0x9bdc06a7L; 0xc19bf174L;
  0xe49b69c1L; 0xefbe4786L; 0x0fc19dc6L; 0x240ca1ccL; 0x2de92c6fL; 0x4a7484aaL; 0x5cb0a9dcL; 0x76f988daL;
  0x983e5152L; 0xa831c66dL; 0xb00327c8L; 0xbf597fc7L; 0xc6e00bf3L; 0xd5a79147L; 0x06ca6351L; 0x14292967L;
  0x27b70a85L; 0x2e1b2138L; 0x4d2c6dfcL; 0x53380d13L; 0x650a7354L; 0x766a0abbL; 0x81c2c92eL; 0x92722c85L;
  0xa2bfe8a1L; 0xa81a664bL; 0xc24b8b70L; 0xc76c51a3L; 0xd192e819L; 0xd6990624L; 0xf40e3585L; 0x106aa070L;
  0x19a4c116L; 0x1e376c08L; 0x2748774cL; 0x34b0bcb5L; 0x391c0cb3L; 0x4ed8aa4aL; 0x5b9cca4fL; 0x682e6ff3L;
  0x748f82eeL; 0x78a5636fL; 0x84c87814L; 0x8cc70208L; 0x90befffaL; 0xa4506cebL; 0xbef9a3f7L; 0xc67178f2L;
|]

let mask = 0xffffffffL
let ( +& ) a b = Int64.logand (Int64.add a b) mask
let ( ^^ ) a b = Int64.logxor a b
let ror x n =
  Int64.logand (Int64.logor (Int64.shift_right_logical x n) (Int64.shift_left x (32 - n))) mask

let compress state block offset =
  let w = Array.make 64 0L in
  for i = 0 to 15 do
    let p = offset + i * 4 in
    let b0 = Int64.of_int (Char.code block.[p] land 0xff) in
    let b1 = Int64.of_int (Char.code block.[p + 1] land 0xff) in
    let b2 = Int64.of_int (Char.code block.[p + 2] land 0xff) in
    let b3 = Int64.of_int (Char.code block.[p + 3] land 0xff) in
    w.(i) <- Int64.logand
      (Int64.logor (Int64.shift_left b0 24)
         (Int64.logor (Int64.shift_left b1 16)
            (Int64.logor (Int64.shift_left b2 8) b3))) mask
  done;
  for i = 16 to 63 do
    let x = w.(i - 15) and y = w.(i - 2) in
    let s0 = (ror x 7) ^^ (ror x 18) ^^ Int64.shift_right_logical x 3 in
    let s1 = (ror y 17) ^^ (ror y 19) ^^ Int64.shift_right_logical y 10 in
    w.(i) <- (w.(i - 16) +& s0 +& w.(i - 7) +& s1)
  done;
  let a = ref state.(0) and b = ref state.(1) and c = ref state.(2) and d = ref state.(3) in
  let e = ref state.(4) and f = ref state.(5) and g = ref state.(6) and h = ref state.(7) in
  for i = 0 to 63 do
    let s1 = (ror !e 6) ^^ (ror !e 11) ^^ (ror !e 25) in
    let ch = Int64.logxor (Int64.logand !e !f) (Int64.logand (Int64.lognot !e) !g) in
    let t1 = !h +& s1 +& ch +& k.(i) +& w.(i) in
    let s0 = (ror !a 2) ^^ (ror !a 13) ^^ (ror !a 22) in
    let maj = Int64.logxor (Int64.logand !a !b) (Int64.logxor (Int64.logand !a !c) (Int64.logand !b !c)) in
    let t2 = s0 +& maj in
    h := !g; g := !f; f := !e; e := !d +& t1;
    d := !c; c := !b; b := !a; a := t1 +& t2
  done;
  state.(0) <- state.(0) +& !a;
  state.(1) <- state.(1) +& !b;
  state.(2) <- state.(2) +& !c;
  state.(3) <- state.(3) +& !d;
  state.(4) <- state.(4) +& !e;
  state.(5) <- state.(5) +& !f;
  state.(6) <- state.(6) +& !g;
  state.(7) <- state.(7) +& !h

let hex data =
  let state = [|
    0x6a09e667L; 0xbb67ae85L; 0x3c6ef372L; 0xa54ff53aL;
    0x510e527fL; 0x9b05688cL; 0x1f83d9abL; 0x5be0cd19L;
  |] in
  let length = String.length data in
  let full = length / 64 in
  for i = 0 to full - 1 do compress state data (i * 64) done;
  let tail = Buffer.create 128 in
  Buffer.add_string tail (String.sub data (full * 64) (length - full * 64));
  Buffer.add_char tail '\128';
  while (Buffer.length tail + 8) mod 64 <> 0 do Buffer.add_char tail '\000' done;
  let bits = Int64.mul (Int64.of_int length) 8L in
  let shift = ref 56 in
  while !shift >= 0 do
    let byte = Int64.logand (Int64.shift_right_logical bits !shift) 0xffL in
    Buffer.add_char tail (Char.chr (Int64.to_int byte));
    shift := !shift - 8
  done;
  let padded = Buffer.contents tail in
  for i = 0 to (String.length padded / 64) - 1 do
    compress state padded (i * 64)
  done;
  String.concat "" (List.init 8 (fun i -> Printf.sprintf "%08Lx" state.(i)))
