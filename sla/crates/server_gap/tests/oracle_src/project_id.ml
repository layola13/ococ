(* Face for Project_id: sha1_hex verbatim from lib/project_id.ml. *)

let sha1_hex text =
  let module I = Int32 in
  let ( +: ) = I.add in
  let ( ^: ) = I.logxor in
  let ( &: ) = I.logand in
  let ( |: ) = I.logor in
  let ( ~: ) = I.lognot in
  let rol x n = I.logor (I.shift_left x n) (I.shift_right_logical x (32 - n)) in
  let len = String.length text in
  let bitlen = Int64.mul (Int64.of_int len) 8L in
  let pad_len = (56 - ((len + 1) mod 64) + 64) mod 64 in
  let total = len + 1 + pad_len + 8 in
  let msg = Bytes.make total '\x00' in
  Bytes.blit_string text 0 msg 0 len;
  Bytes.set msg len '\x80';
  for i = 0 to 7 do
    Bytes.set msg (total - 1 - i)
      (Char.chr
         (Int64.to_int (Int64.logand (Int64.shift_right_logical bitlen (8 * i)) 0xffL)))
  done;
  let h =
    [|
      0x67452301l; 0xefcdab89l; 0x98badcfel; 0x10325476l; 0xc3d2e1f0l;
    |]
  in
  let w = Array.make 80 0l in
  for block = 0 to total / 64 - 1 do
    for i = 0 to 15 do
      let o = block * 64 + i * 4 in
      w.(i) <-
        I.logor
          (I.shift_left (I.of_int (Char.code (Bytes.get msg o))) 24)
          (I.logor
             (I.shift_left (I.of_int (Char.code (Bytes.get msg (o + 1)))) 16)
             (I.logor
                (I.shift_left (I.of_int (Char.code (Bytes.get msg (o + 2)))) 8)
                (I.of_int (Char.code (Bytes.get msg (o + 3))))))
    done;
    for i = 16 to 79 do
      w.(i) <- rol (w.(i - 3) ^: w.(i - 8) ^: w.(i - 14) ^: w.(i - 16)) 1
    done;
    let a = ref h.(0) and b = ref h.(1) and c = ref h.(2) in
    let d = ref h.(3) and e = ref h.(4) in
    for i = 0 to 79 do
      let f, k =
        if i < 20 then
          ((!b &: !c) |: (~: !b &: !d), 0x5a827999l)
        else if i < 40 then (!b ^: !c ^: !d, 0x6ed9eba1l)
        else if i < 60 then
          ((!b &: !c) |: (!b &: !d) |: (!c &: !d), 0x8f1bbcdcl)
        else (!b ^: !c ^: !d, 0xca62c1d6l)
      in
      let tmp = rol !a 5 +: f +: !e +: k +: w.(i) in
      e := !d;
      d := !c;
      c := rol !b 30;
      b := !a;
      a := tmp
    done;
    h.(0) <- h.(0) +: !a;
    h.(1) <- h.(1) +: !b;
    h.(2) <- h.(2) +: !c;
    h.(3) <- h.(3) +: !d;
    h.(4) <- h.(4) +: !e
  done;
  let buf = Buffer.create 40 in
  Array.iter (fun x -> Buffer.add_string buf (Printf.sprintf "%08lx" x)) h;
  Buffer.contents buf

