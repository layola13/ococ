(* Differential stub for Machine_link (diff8 only): deterministic
   stand-ins for the openssl/base64/AES/random surface push_crypto
   uses. The Rattle port takes these as injected closures; the
   driver injects byte-identical fakes. base64 is the real codec
   (encode verbatim from lib/machine_link.ml; decode strict:
   canonical alphabet, padding only at end, length mod 4 <> 1 --
   matching Http_server.base64_decode acceptance probed in
   probe.ml against agree/seal canonicality checks). *)

let base64_encode text =
  let alphabet =
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
  in
  let buf = Buffer.create ((String.length text + 2) / 3 * 4) in
  let rec go i =
    if i < String.length text then begin
      let a = Char.code text.[i] in
      let b = if i + 1 < String.length text then Char.code text.[i + 1] else 0 in
      let c = if i + 2 < String.length text then Char.code text.[i + 2] else 0 in
      Buffer.add_char buf alphabet.[a lsr 2];
      Buffer.add_char buf alphabet.[((a land 3) lsl 4) lor (b lsr 4)];
      Buffer.add_char buf
        (if i + 1 < String.length text then
           alphabet.[((b land 15) lsl 2) lor (c lsr 6)]
         else '=');
      Buffer.add_char buf
        (if i + 2 < String.length text then alphabet.[c land 63] else '=');
      go (i + 3)
    end
  in
  go 0;
  Buffer.contents buf

let b64_value = function
  | 'A' .. 'Z' as c -> Char.code c - Char.code 'A'
  | 'a' .. 'z' as c -> Char.code c - Char.code 'a' + 26
  | '0' .. '9' as c -> Char.code c - Char.code '0' + 52
  | '+' -> 62
  | '/' -> 63
  | _ -> -1

let base64_decode text =
  let n = String.length text in
  if n mod 4 = 1 then None
  else
    let pad =
      if n >= 2 && text.[n - 1] = '=' && text.[n - 2] = '=' then 2
      else if n >= 1 && text.[n - 1] = '=' then 1
      else 0
    in
    let body = n - pad in
    let rec valid i = i >= body || (b64_value text.[i] >= 0 && valid (i + 1)) in
    if (pad > 0 && n mod 4 <> 0) || not (valid 0) then None
    else
      let buf = Buffer.create (n * 3 / 4 + 3) in
      let rec go i acc bits =
        if i < body then
          let acc = (acc lsl 6) lor b64_value text.[i] in
          let bits = bits + 6 in
          if bits >= 8 then begin
            let bits = bits - 8 in
            Buffer.add_char buf (Char.chr ((acc lsr bits) land 0xff));
            go (i + 1) (acc land ((1 lsl bits) - 1)) bits
          end
          else go (i + 1) acc bits
      in
      go 0 0 0;
      Some (Buffer.contents buf)

let hex_bytes hex =
  let value = function
    | '0' .. '9' as c -> Char.code c - Char.code '0'
    | 'a' .. 'f' as c -> Char.code c - Char.code 'a' + 10
    | 'A' .. 'F' as c -> Char.code c - Char.code 'A' + 10
    | _ -> invalid_arg "hex_bytes"
  in
  String.init (String.length hex / 2) (fun i ->
      Char.chr ((value hex.[2 * i] lsl 4) lor value hex.[(2 * i) + 1]))

(* Fake openssl: genpkey returns a fixed DER blob; pkey -pubout
   returns SPKI prefix + fixed 65-byte point derived from the DER
   contents passed as the temp "path"; pkeyutl -derive returns a
   fixed 32-byte shared secret derived from key+peer contents.
   Special DER markers exercise failure branches:
   "FAILGEN" genpkey fails, "BADSPKI" pubout wrong prefix,
   "SHORTSPKI" pubout short, "FAILDERIVE" derive fails,
   "SHORTSHARED" derive short. *)
let spki_prefix =
  hex_bytes "3059301306072a8648ce3d020106082a8648ce3d030107034200"

let pattern n seed =
  String.init n (fun i -> Char.chr ((seed + (i * 37)) land 0xff))

let run_openssl args ~stdin:_ =
  match args with
  | "genpkey" :: _ -> Some "FAKEDER"
  | "pkey" :: _ -> (
      (* path argument carries DER contents in this stub *)
      let der = List.nth args 4 in
      match der with
      | "BADSPKI" -> Some (pattern (String.length spki_prefix + 65) 7)
      | "SHORTSPKI" -> Some (spki_prefix ^ pattern 64 3)
      | _ -> Some (spki_prefix ^ ("\004" ^ pattern 64 11)))
  | "pkeyutl" :: _ -> (
      let key = List.nth args 3 in
      match key with
      | "FAILDERIVE" -> None
      | "SHORTSHARED" -> Some (pattern 31 5)
      | _ -> Some (pattern 32 23))
  | _ -> None

(* genpkey failure marker is injected via stdin in probe by
   swapping this ref; simpler: a global mode. *)
let genpkey_mode = ref "ok"

let run_openssl args ~stdin =
  match args with
  | "genpkey" :: _ -> (
      match !genpkey_mode with
      | "fail" -> None
      | mode -> Some mode)
  | _ -> run_openssl args ~stdin

let with_temp_file contents f = f contents

let random_bytes count = pattern count 91

(* Fake AES-256-GCM: xor keystream from key/nonce/ad + 16-byte
   tag = first 16 of sha-like pattern over key/nonce/ad/body.
   Deterministic and reversible; tag mismatch -> None. *)
let fake_tag ~key ~nonce ~ad body =
  let seed =
    String.fold_left (fun a c -> (a * 31 + Char.code c) land 0xff) 0
      (key ^ nonce ^ ad ^ body)
  in
  pattern 16 seed

let fake_crypt ~key ~nonce text =
  String.mapi
    (fun i c ->
      Char.chr
        (Char.code c
        lxor Char.code key.[i mod String.length key]
        lxor Char.code nonce.[i mod String.length nonce]
        lxor (i land 0xff)))
    text

let aes_gcm_encrypt ~key ~nonce ~ad plaintext =
  let body = fake_crypt ~key ~nonce plaintext in
  body ^ fake_tag ~key ~nonce ~ad body

let aes_gcm_decrypt ~key ~nonce ~ad ciphertext =
  if String.length ciphertext < 16 then None
  else
    let body = String.sub ciphertext 0 (String.length ciphertext - 16) in
    let tag = String.sub ciphertext (String.length ciphertext - 16) 16 in
    if tag = fake_tag ~key ~nonce ~ad body then
      Some (fake_crypt ~key ~nonce body)
    else None
