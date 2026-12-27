(* cxu relay share (web relayShare.ts semantics, interop):
   "cxu-niumao-" + base91(flag | salt16 | iv12 | AES-256-GCM(
   PBKDF2-HMAC-SHA256(password, salt, 150000),
   flag=1 ? deflate-raw(json) : json))
   json = {schema:"codex-ultra.relay-share.v1", provider}.
   Export writes flag 0 (the web decrypt accepts both);
   import handles flag 1 via the inflate below. *)

let prefix = "cxu-niumao-"
let schema = "codex-ultra.relay-share.v1"
let iterations = 150_000

let alphabet =
  "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz!#$%&'()*+,/:;<=>?@[\\]^_`{|}~"

let strip_whitespace value =
  String.concat ""
    (String.split_on_char ' '
       (String.concat " "
          (String.split_on_char '\n'
             (String.concat " "
                (String.split_on_char '\t'
                   (String.concat " "
                      (String.split_on_char '\r' value)))))))

let is_share_text value =
  let text = strip_whitespace value in
  String.length text >= String.length prefix + 8
  && String.sub text 0 (String.length prefix) = prefix

(* ---------- base91 (web alphabet/order) ---------- *)

let encode_base91 bytes =
  let out = Buffer.create (String.length bytes * 2) in
  let acc = ref 0 and bits = ref 0 in
  String.iter
    (fun c ->
      acc := !acc lor (Char.code c lsl !bits);
      bits := !bits + 8;
      if !bits > 13 then begin
        let value = !acc land 8191 in
        if value > 88 then begin
          Buffer.add_char out alphabet.[value mod 91];
          Buffer.add_char out alphabet.[value / 91];
          acc := !acc lsr 13;
          bits := !bits - 13
        end
        else begin
          let value15 = !acc land 16383 in
          Buffer.add_char out alphabet.[value15 mod 91];
          Buffer.add_char out alphabet.[value15 / 91];
          acc := !acc lsr 14;
          bits := !bits - 14
        end
      end)
    bytes;
  if !bits > 0 then begin
    Buffer.add_char out alphabet.[!acc mod 91];
    if !bits > 7 || !acc > 90 then
      Buffer.add_char out alphabet.[!acc / 91]
  end;
  Buffer.contents out

let decode_base91 text =
  let values = Array.make 256 (-1) in
  String.iteri (fun i c -> values.(Char.code c) <- i) alphabet;
  let out = Buffer.create (String.length text) in
  let acc = ref 0 and bits = ref 0 and pending = ref (-1) in
  let push_byte () =
    Buffer.add_char out (Char.chr (!acc land 255));
    acc := !acc lsr 8;
    bits := !bits - 8
  in
  let valid = ref true in
  String.iter
    (fun c ->
      let value = values.(Char.code c) in
      if value < 0 then valid := false
      else if !pending < 0 then pending := value
      else begin
        let combined = !pending + (value * 91) in
        acc := !acc lor (combined lsl !bits);
        bits := !bits + (if combined land 8191 > 88 then 13 else 14);
        while !bits >= 8 do push_byte () done;
        pending := -1
      end)
    text;
  if not !valid then None
  else begin
    if !pending >= 0 then begin
      acc := !acc lor (!pending lsl !bits);
      bits := !bits + 7;
      while !bits >= 8 do push_byte () done
    end;
    Some (Buffer.contents out)
  end

(* format check before asking for a password (user order) *)
let validate_format value =
  let text = strip_whitespace value in
  if not (is_share_text text) then Error "不是 Codex Ultra 分享内容"
  else
    match
      decode_base91
        (String.sub text (String.length prefix)
           (String.length text - String.length prefix))
    with
    | None -> Error "分享内容格式无效"
    | Some packed ->
        if String.length packed < 1 + 16 + 12 + 16 then
          Error "分享内容格式无效"
        else if packed.[0] <> '\000' && packed.[0] <> '\001' then
          Error "分享内容格式无效"
        else Ok packed

(* ---------- SHA-256 / HMAC / PBKDF2 ---------- *)

let sha256_k =
  [|
    0x428a2f98l; 0x71374491l; 0xb5c0fbcfl; 0xe9b5dba5l; 0x3956c25bl;
    0x59f111f1l; 0x923f82a4l; 0xab1c5ed5l; 0xd807aa98l; 0x12835b01l;
    0x243185bel; 0x550c7dc3l; 0x72be5d74l; 0x80deb1fel; 0x9bdc06a7l;
    0xc19bf174l; 0xe49b69c1l; 0xefbe4786l; 0x0fc19dc6l; 0x240ca1ccl;
    0x2de92c6fl; 0x4a7484aal; 0x5cb0a9dcl; 0x76f988dal; 0x983e5152l;
    0xa831c66dl; 0xb00327c8l; 0xbf597fc7l; 0xc6e00bf3l; 0xd5a79147l;
    0x06ca6351l; 0x14292967l; 0x27b70a85l; 0x2e1b2138l; 0x4d2c6dfcl;
    0x53380d13l; 0x650a7354l; 0x766a0abbl; 0x81c2c92el; 0x92722c85l;
    0xa2bfe8a1l; 0xa81a664bl; 0xc24b8b70l; 0xc76c51a3l; 0xd192e819l;
    0xd6990624l; 0xf40e3585l; 0x106aa070l; 0x19a4c116l; 0x1e376c08l;
    0x2748774cl; 0x34b0bcb5l; 0x391c0cb3l; 0x4ed8aa4al; 0x5b9cca4fl;
    0x682e6ff3l; 0x748f82eel; 0x78a5636fl; 0x84c87814l; 0x8cc70208l;
    0x90befffal; 0xa4506cebl; 0xbef9a3f7l; 0xc67178f2l;
  |]

let sha256 text =
  let ( +: ) = Int32.add in
  let rotr x n =
    Int32.logor (Int32.shift_right_logical x n)
      (Int32.shift_left x (32 - n))
  in
  let len = String.length text in
  let padded_len = ((len + 9 + 63) / 64) * 64 in
  let msg = Bytes.make padded_len '\000' in
  Bytes.blit_string text 0 msg 0 len;
  Bytes.set msg len '\128';
  let bitlen = Int64.mul (Int64.of_int len) 8L in
  for i = 0 to 7 do
    Bytes.set msg (padded_len - 1 - i)
      (Char.chr
         (Int64.to_int
            (Int64.logand (Int64.shift_right_logical bitlen (i * 8))
               0xffL)))
  done;
  let h =
    [|
      0x6a09e667l; 0xbb67ae85l; 0x3c6ef372l; 0xa54ff53al;
      0x510e527fl; 0x9b05688cl; 0x1f83d9abl; 0x5be0cd19l;
    |]
  in
  let w = Array.make 64 0l in
  for block = 0 to padded_len / 64 - 1 do
    for i = 0 to 15 do
      let o = (block * 64) + (i * 4) in
      w.(i) <-
        Int32.logor
          (Int32.shift_left (Int32.of_int (Char.code (Bytes.get msg o))) 24)
          (Int32.logor
             (Int32.shift_left
                (Int32.of_int (Char.code (Bytes.get msg (o + 1)))) 16)
             (Int32.logor
                (Int32.shift_left
                   (Int32.of_int (Char.code (Bytes.get msg (o + 2)))) 8)
                (Int32.of_int (Char.code (Bytes.get msg (o + 3))))))
    done;
    for i = 16 to 63 do
      let s0 =
        Int32.logxor (rotr w.(i - 15) 7)
          (Int32.logxor (rotr w.(i - 15) 18)
             (Int32.shift_right_logical w.(i - 15) 3))
      in
      let s1 =
        Int32.logxor (rotr w.(i - 2) 17)
          (Int32.logxor (rotr w.(i - 2) 19)
             (Int32.shift_right_logical w.(i - 2) 10))
      in
      w.(i) <- w.(i - 16) +: s0 +: w.(i - 7) +: s1
    done;
    let a = ref h.(0) and b = ref h.(1) and c = ref h.(2)
    and d = ref h.(3) and e = ref h.(4) and f = ref h.(5)
    and g = ref h.(6) and hh = ref h.(7) in
    for i = 0 to 63 do
      let s1 =
        Int32.logxor (rotr !e 6)
          (Int32.logxor (rotr !e 11) (rotr !e 25))
      in
      let ch =
        Int32.logxor (Int32.logand !e !f)
          (Int32.logand (Int32.lognot !e) !g)
      in
      let t1 = !hh +: s1 +: ch +: sha256_k.(i) +: w.(i) in
      let s0 =
        Int32.logxor (rotr !a 2)
          (Int32.logxor (rotr !a 13) (rotr !a 22))
      in
      let maj =
        Int32.logxor (Int32.logand !a !b)
          (Int32.logxor (Int32.logand !a !c) (Int32.logand !b !c))
      in
      let t2 = s0 +: maj in
      hh := !g; g := !f; f := !e; e := !d +: t1;
      d := !c; c := !b; b := !a; a := t1 +: t2
    done;
    h.(0) <- h.(0) +: !a; h.(1) <- h.(1) +: !b;
    h.(2) <- h.(2) +: !c; h.(3) <- h.(3) +: !d;
    h.(4) <- h.(4) +: !e; h.(5) <- h.(5) +: !f;
    h.(6) <- h.(6) +: !g; h.(7) <- h.(7) +: !hh
  done;
  let out = Bytes.create 32 in
  Array.iteri
    (fun i v ->
      for j = 0 to 3 do
        Bytes.set out ((i * 4) + j)
          (Char.chr
             (Int32.to_int
                (Int32.logand
                   (Int32.shift_right_logical v (24 - (j * 8)))
                   0xffl)))
      done)
    h;
  Bytes.to_string out

let hmac_sha256 ~key message =
  let key = if String.length key > 64 then sha256 key else key in
  let key = key ^ String.make (64 - String.length key) '\000' in
  let xor_pad pad =
    String.init 64 (fun i ->
        Char.chr (Char.code key.[i] lxor pad))
  in
  sha256 (xor_pad 0x5c ^ sha256 (xor_pad 0x36 ^ message))

let pbkdf2 ~password ~salt =
  (* dkLen 32 = one block *)
  let u = ref (hmac_sha256 ~key:password (salt ^ "\000\000\000\001")) in
  let acc = Bytes.of_string !u in
  for _ = 2 to iterations do
    u := hmac_sha256 ~key:password !u;
    for i = 0 to 31 do
      Bytes.set acc i
        (Char.chr (Char.code (Bytes.get acc i) lxor Char.code !u.[i]))
    done
  done;
  Bytes.to_string acc

(* ---------- AES-256 (encrypt block only; GCM uses CTR) ---------- *)

let gf_mul a b =
  let rec go a b acc =
    if b = 0 then acc
    else
      go
        (if a land 0x80 <> 0 then ((a lsl 1) land 0xff) lxor 0x1b
         else (a lsl 1) land 0xff)
        (b lsr 1)
        (if b land 1 <> 0 then acc lxor a else acc)
  in
  go a b 0

let sbox =
  let inv =
    Array.init 256 (fun i ->
        if i = 0 then 0
        else begin
          let r = ref 1 in
          for _ = 1 to 254 do r := gf_mul !r i done;
          !r
        end)
  in
  Array.init 256 (fun i ->
      let x = inv.(i) in
      let rot n = ((x lsl n) lor (x lsr (8 - n))) land 0xff in
      x lxor rot 1 lxor rot 2 lxor rot 3 lxor rot 4 lxor 0x63)

let aes256_expand key =
  let w = Array.make 240 0 in
  for i = 0 to 31 do w.(i) <- Char.code key.[i] done;
  let rcon = ref 1 in
  for i = 8 to 59 do
    let t = Array.init 4 (fun j -> w.(((i - 1) * 4) + j)) in
    if i mod 8 = 0 then begin
      let t0 = t.(0) in
      t.(0) <- sbox.(t.(1)) lxor !rcon;
      t.(1) <- sbox.(t.(2));
      t.(2) <- sbox.(t.(3));
      t.(3) <- sbox.(t0);
      rcon := gf_mul !rcon 2
    end
    else if i mod 8 = 4 then
      for j = 0 to 3 do t.(j) <- sbox.(t.(j)) done;
    for j = 0 to 3 do
      w.((i * 4) + j) <- w.(((i - 8) * 4) + j) lxor t.(j)
    done
  done;
  w

let aes256_encrypt_block w input =
  let s = Array.init 16 (fun i -> Char.code input.[i]) in
  let add_round round =
    for i = 0 to 15 do s.(i) <- s.(i) lxor w.((round * 16) + i) done
  in
  add_round 0;
  for round = 1 to 14 do
    for i = 0 to 15 do s.(i) <- sbox.(s.(i)) done;
    (* ShiftRows: state is column-major, index = row + 4*col *)
    let t = Array.copy s in
    for row = 0 to 3 do
      for col = 0 to 3 do
        s.(row + (4 * col)) <- t.(row + (4 * ((col + row) mod 4)))
      done
    done;
    if round < 14 then
      for col = 0 to 3 do
        let a0 = s.(4 * col) and a1 = s.((4 * col) + 1)
        and a2 = s.((4 * col) + 2) and a3 = s.((4 * col) + 3) in
        s.(4 * col) <-
          gf_mul a0 2 lxor gf_mul a1 3 lxor a2 lxor a3;
        s.((4 * col) + 1) <-
          a0 lxor gf_mul a1 2 lxor gf_mul a2 3 lxor a3;
        s.((4 * col) + 2) <-
          a0 lxor a1 lxor gf_mul a2 2 lxor gf_mul a3 3;
        s.((4 * col) + 3) <-
          gf_mul a0 3 lxor a1 lxor a2 lxor gf_mul a3 2
      done;
    add_round round
  done;
  String.init 16 (fun i -> Char.chr s.(i))

(* ---------- AES-GCM ---------- *)

let ghash_mul x y =
  (* GF(2^128), GCM bit reflection *)
  let z = Bytes.make 16 '\000' in
  let v = Bytes.of_string y in
  for i = 0 to 15 do
    for bit = 7 downto 0 do
      if Char.code x.[i] land (1 lsl bit) <> 0 then
        for j = 0 to 15 do
          Bytes.set z j
            (Char.chr (Char.code (Bytes.get z j) lxor Char.code (Bytes.get v j)))
        done;
      let lsb = Char.code (Bytes.get v 15) land 1 in
      for j = 15 downto 1 do
        Bytes.set v j
          (Char.chr
             ((Char.code (Bytes.get v j) lsr 1)
              lor ((Char.code (Bytes.get v (j - 1)) land 1) lsl 7)))
      done;
      Bytes.set v 0 (Char.chr (Char.code (Bytes.get v 0) lsr 1));
      if lsb <> 0 then
        Bytes.set v 0 (Char.chr (Char.code (Bytes.get v 0) lxor 0xe1))
    done
  done;
  Bytes.to_string z

let xor_str a b =
  String.init (String.length a) (fun i ->
      Char.chr (Char.code a.[i] lxor Char.code b.[i]))

let gcm_crypt ~key ~iv data =
  let w = aes256_expand key in
  let j0 = iv ^ "\000\000\000\001" in
  let out = Buffer.create (String.length data) in
  let counter = ref 2 in
  let offset = ref 0 in
  while !offset < String.length data do
    let ctr_block =
      iv
      ^ String.init 4 (fun i ->
            Char.chr ((!counter lsr (24 - (i * 8))) land 0xff))
    in
    let keystream = aes256_encrypt_block w ctr_block in
    let take = min 16 (String.length data - !offset) in
    for i = 0 to take - 1 do
      Buffer.add_char out
        (Char.chr
           (Char.code data.[!offset + i] lxor Char.code keystream.[i]))
    done;
    offset := !offset + take;
    incr counter
  done;
  (Buffer.contents out, w, j0)

let gcm_tag w j0 ciphertext =
  let h = aes256_encrypt_block w (String.make 16 '\000') in
  let y = ref (String.make 16 '\000') in
  let offset = ref 0 in
  while !offset < String.length ciphertext do
    let take = min 16 (String.length ciphertext - !offset) in
    let block =
      String.sub ciphertext !offset take
      ^ String.make (16 - take) '\000'
    in
    y := ghash_mul (xor_str !y block) h;
    offset := !offset + take
  done;
  let len_block =
    String.make 8 '\000'
    ^ String.init 8 (fun i ->
          Char.chr
            ((String.length ciphertext * 8) lsr (56 - (i * 8)) land 0xff))
  in
  y := ghash_mul (xor_str !y len_block) h;
  xor_str !y (aes256_encrypt_block w j0)

let gcm_encrypt ~key ~iv plaintext =
  let ciphertext, w, j0 = gcm_crypt ~key ~iv plaintext in
  ciphertext ^ gcm_tag w j0 ciphertext

let gcm_decrypt ~key ~iv data =
  if String.length data < 16 then None
  else
    let ciphertext =
      String.sub data 0 (String.length data - 16)
    in
    let tag = String.sub data (String.length data - 16) 16 in
    let plaintext, w, j0 = gcm_crypt ~key ~iv ciphertext in
    if gcm_tag w j0 ciphertext = tag then Some plaintext else None

(* ---------- inflate (deflate-raw, RFC 1951) ---------- *)

exception Inflate_error

let inflate data =
  let pos = ref 0 in
  let bitbuf = ref 0 and bitcnt = ref 0 in
  let bits n =
    while !bitcnt < n do
      if !pos >= String.length data then raise Inflate_error;
      bitbuf := !bitbuf lor (Char.code data.[!pos] lsl !bitcnt);
      incr pos;
      bitcnt := !bitcnt + 8
    done;
    let v = !bitbuf land ((1 lsl n) - 1) in
    bitbuf := !bitbuf lsr n;
    bitcnt := !bitcnt - n;
    v
  in
  let out = Buffer.create 4096 in
  let build_huffman lengths =
    let max_len = Array.fold_left max 0 lengths in
    let bl_count = Array.make (max_len + 1) 0 in
    Array.iter (fun l -> if l > 0 then bl_count.(l) <- bl_count.(l) + 1) lengths;
    let next_code = Array.make (max_len + 1) 0 in
    let code = ref 0 in
    for i = 1 to max_len do
      code := (!code + bl_count.(i - 1)) lsl 1;
      next_code.(i) <- !code
    done;
    let table = Hashtbl.create 512 in
    Array.iteri
      (fun sym len ->
        if len > 0 then begin
          Hashtbl.replace table (len, next_code.(len)) sym;
          next_code.(len) <- next_code.(len) + 1
        end)
      lengths;
    (max_len, table)
  in
  let decode (max_len, table) =
    let code = ref 0 in
    let rec go len =
      if len > max_len then raise Inflate_error;
      code := (!code lsl 1) lor bits 1;
      match Hashtbl.find_opt table (len, !code) with
      | Some sym -> sym
      | None -> go (len + 1)
    in
    go 1
  in
  let length_base =
    [| 3; 4; 5; 6; 7; 8; 9; 10; 11; 13; 15; 17; 19; 23; 27; 31;
       35; 43; 51; 59; 67; 83; 99; 115; 131; 163; 195; 227; 258 |]
  in
  let length_extra =
    [| 0; 0; 0; 0; 0; 0; 0; 0; 1; 1; 1; 1; 2; 2; 2; 2; 3; 3; 3;
       3; 4; 4; 4; 4; 5; 5; 5; 5; 0 |]
  in
  let dist_base =
    [| 1; 2; 3; 4; 5; 7; 9; 13; 17; 25; 33; 49; 65; 97; 129;
       193; 257; 385; 513; 769; 1025; 1537; 2049; 3073; 4097;
       6145; 8193; 12289; 16385; 24577 |]
  in
  let dist_extra =
    [| 0; 0; 0; 0; 1; 1; 2; 2; 3; 3; 4; 4; 5; 5; 6; 6; 7; 7; 8;
       8; 9; 9; 10; 10; 11; 11; 12; 12; 13; 13 |]
  in
  let rec block () =
    let final = bits 1 in
    let btype = bits 2 in
    (match btype with
     | 0 ->
         bitbuf := 0; bitcnt := 0;
         if !pos + 4 > String.length data then raise Inflate_error;
         let len =
           Char.code data.[!pos] lor (Char.code data.[!pos + 1] lsl 8)
         in
         pos := !pos + 4;
         if !pos + len > String.length data then raise Inflate_error;
         Buffer.add_substring out data !pos len;
         pos := !pos + len
     | 1 | 2 ->
         let lit_lengths, dist_lengths =
           if btype = 1 then begin
             let lit = Array.make 288 8 in
             for i = 144 to 255 do lit.(i) <- 9 done;
             for i = 256 to 279 do lit.(i) <- 7 done;
             (lit, Array.make 32 5)
           end
           else begin
             let hlit = bits 5 + 257 in
             let hdist = bits 5 + 1 in
             let hclen = bits 4 + 4 in
             let order =
               [| 16; 17; 18; 0; 8; 7; 9; 6; 10; 5; 11; 4; 12; 3;
                  13; 2; 14; 1; 15 |]
             in
             let code_lengths = Array.make 19 0 in
             for i = 0 to hclen - 1 do
               code_lengths.(order.(i)) <- bits 3
             done;
             let code_huff = build_huffman code_lengths in
             let lengths = Array.make (hlit + hdist) 0 in
             let i = ref 0 in
             while !i < hlit + hdist do
               let sym = decode code_huff in
               if sym < 16 then begin
                 lengths.(!i) <- sym;
                 incr i
               end
               else if sym = 16 then begin
                 if !i = 0 then raise Inflate_error;
                 let prev = lengths.(!i - 1) in
                 let repeat = 3 + bits 2 in
                 for _ = 1 to repeat do
                   if !i >= hlit + hdist then raise Inflate_error;
                   lengths.(!i) <- prev;
                   incr i
                 done
               end
               else if sym = 17 then begin
                 let repeat = 3 + bits 3 in
                 i := !i + repeat;
                 if !i > hlit + hdist then raise Inflate_error
               end
               else begin
                 let repeat = 11 + bits 7 in
                 i := !i + repeat;
                 if !i > hlit + hdist then raise Inflate_error
               end
             done;
             ( Array.sub lengths 0 hlit,
               Array.sub lengths hlit hdist )
           end
         in
         let lit_huff = build_huffman lit_lengths in
         let dist_huff = build_huffman dist_lengths in
         let rec symbols () =
           let sym = decode lit_huff in
           if sym < 256 then begin
             Buffer.add_char out (Char.chr sym);
             symbols ()
           end
           else if sym = 256 then ()
           else begin
             let idx = sym - 257 in
             if idx >= Array.length length_base then
               raise Inflate_error;
             let length =
               length_base.(idx) + bits length_extra.(idx)
             in
             let dsym = decode dist_huff in
             if dsym >= Array.length dist_base then
               raise Inflate_error;
             let dist = dist_base.(dsym) + bits dist_extra.(dsym) in
             let start = Buffer.length out - dist in
             if start < 0 then raise Inflate_error;
             for j = 0 to length - 1 do
               Buffer.add_char out (Buffer.nth out (start + j))
             done;
             symbols ()
           end
         in
         symbols ()
     | _ -> raise Inflate_error);
    if final = 0 then block ()
  in
  try
    block ();
    Some (Buffer.contents out)
  with Inflate_error -> None

(* ---------- share encrypt / decrypt ---------- *)

(* Reuse cxu_common's secure random caliber: native Windows
   has no /dev/urandom, and opening it directly made share
   export throw there.  secure_random_bytes falls back when
   the urandom path is absent. *)
let random_bytes n = Cxu_common.secure_random_bytes n

let encrypt_share ~provider ~password =
  let secret = String.trim password in
  if secret = "" then Error "分享密码不能为空"
  else
    let payload =
      Json.Object
        [ ("schema", Json.String schema); ("provider", provider) ]
    in
    let plain = Json.to_string payload in
    let salt = random_bytes 16 in
    let iv = random_bytes 12 in
    let key = pbkdf2 ~password:secret ~salt in
    let ciphertext = gcm_encrypt ~key ~iv plain in
    Ok (prefix ^ encode_base91 ("\000" ^ salt ^ iv ^ ciphertext))

let decrypt_share ~text ~password =
  match validate_format text with
  | Error _ as e -> e
  | Ok packed -> (
      let flag = packed.[0] in
      let salt = String.sub packed 1 16 in
      let iv = String.sub packed 17 12 in
      let ciphertext =
        String.sub packed 29 (String.length packed - 29)
      in
      let key = pbkdf2 ~password:(String.trim password) ~salt in
      match gcm_decrypt ~key ~iv ciphertext with
      | None -> Error "分享内容或密码无效"
      | Some decoded -> (
          let plain =
            if flag = '\001' then inflate decoded else Some decoded
          in
          match plain with
          | None -> Error "分享内容或密码无效"
          | Some plain -> (
              match Json.parse plain with
              | Ok json
                when (match Json.find "schema" json with
                      | Some (Json.String s) -> s = schema
                      | _ -> false) -> (
                  match Json.find "provider" json with
                  | Some (Json.Object _ as provider) -> Ok provider
                  | _ -> Error "分享内容格式无效")
              | _ -> Error "分享内容格式无效")))
