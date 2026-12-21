(* Oracle driver for the machine_link differential: drives the
   real lib/machine_link.ml (oracle_src verbatim) over canonical
   cases mirrored case-for-case by machine_link_harness.sla.
   argv.(1) is the fixture directory (real FS fixture); canonical
   output replaces that path with /cwd. Nondeterministic inputs
   (urandom bytes behind uuid/grant/invite secrets, wall clock,
   pids, mtimes, directory sizes) are canonicalized by the
   helpers below; everything else is exact. *)

let fixture_dir = Sys.argv.(1)

let esc s =
  let buf = Buffer.create (String.length s + 2) in
  Buffer.add_char buf '"';
  String.iter
    (fun c ->
      let b = Char.code c in
      if c = '"' then Buffer.add_string buf "\\\""
      else if c = '\\' then Buffer.add_string buf "\\\\"
      else if c = '\n' then Buffer.add_string buf "\\n"
      else if c = '\r' then Buffer.add_string buf "\\r"
      else if c = '\t' then Buffer.add_string buf "\\t"
      else if b < 32 || b >= 127 then
        Buffer.add_string buf (Printf.sprintf "\\x%02x" b)
      else Buffer.add_char buf c)
    s;
  Buffer.add_char buf '"';
  Buffer.contents buf

let hex s =
  let buf = Buffer.create (String.length s * 2) in
  String.iter (fun c -> Printf.bprintf buf "%02x" (Char.code c)) s;
  Buffer.contents buf

let unhex = Machine_link.hex_bytes

let b2s b = if b then "1" else "0"
let oi = function None -> "-" | Some n -> string_of_int n
let ob = function None -> "-" | Some b -> b2s b
let os_ = function None -> "-" | Some s -> esc s
let oh = function None -> "-" | Some s -> hex s
let bits f = Printf.sprintf "%Lu" (Int64.bits_of_float f)

let replace_all s needle replacement =
  let n = String.length s and m = String.length needle in
  if m = 0 then s
  else
    let buf = Buffer.create n in
    let rec go i =
      if i >= n then ()
      else if i + m <= n && String.sub s i m = needle then begin
        Buffer.add_string buf replacement;
        go (i + m)
      end
      else begin
        Buffer.add_char buf s.[i];
        go (i + 1)
      end
    in
    go 0;
    Buffer.contents buf

let canon s = replace_all s fixture_dir "/cwd"

let line s = print_endline (canon s)

(* --- canonicalization of nondeterministic values --- *)

let uuid_map : (string, string) Hashtbl.t = Hashtbl.create 16
let uuid_count = ref 0

let is_uuid_shape s =
  String.length s = 36
  && s.[8] = '-' && s.[13] = '-' && s.[18] = '-' && s.[23] = '-'
  &&
  let hexdigit c =
    (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')
  in
  let rec go i =
    i >= 36
    || ((i = 8 || i = 13 || i = 18 || i = 23 || hexdigit s.[i]) && go (i + 1))
  in
  go 0

let cuuid s =
  match Hashtbl.find_opt uuid_map s with
  | Some mapped -> mapped
  | None ->
      incr uuid_count;
      let mapped = "U" ^ string_of_int !uuid_count in
      Hashtbl.replace uuid_map s mapped;
      mapped

let token_map : (string, string) Hashtbl.t = Hashtbl.create 8
let token_count = ref 0

let ctoken s =
  match Hashtbl.find_opt token_map s with
  | Some mapped -> mapped
  | None ->
      incr token_count;
      let mapped = "T" ^ string_of_int !token_count in
      Hashtbl.replace token_map s mapped;
      mapped

(* Walk a JSON value canonicalizing: mtimeMs -> 0, pid numbers ->
   4242, directory sizes -> 0, uuid-shaped strings -> U<n>,
   "token" string values -> T<n>. *)
let rec canon_json = function
  | Json.Object fields ->
      let is_dir =
        List.assoc_opt "type" fields = Some (Json.String "directory")
        && List.mem_assoc "size" fields
        && List.mem_assoc "mtimeMs" fields
      in
      Json.Object
        (List.map
           (fun (key, value) ->
             let value =
               match (key, value) with
               | "mtimeMs", Json.Number _ -> Json.Number "0"
               | "pid", Json.Number _ -> Json.Number "4242"
               | "size", Json.Number _ when is_dir -> Json.Number "0"
               | "token", Json.String token -> Json.String (ctoken token)
               | _, Json.String s when is_uuid_shape s -> Json.String (cuuid s)
               | _ -> canon_json value
             in
             (key, value))
           fields)
  | Json.Array items -> Json.Array (List.map canon_json items)
  | Json.String s when is_uuid_shape s -> Json.String (cuuid s)
  | other -> other

let jshow j = esc (Json.to_string (canon_json j))
let oj = function None -> "-" | Some j -> jshow j

let parse s = match Json.parse s with Ok v -> v | Error _ -> Json.Null

(* Replace digit runs of length >= 12 (ms timestamps / expiries)
   with NOW, for exec-log canonicalization. *)
let canon_digits s =
  let n = String.length s in
  let buf = Buffer.create n in
  let rec go i =
    if i < n then
      if s.[i] >= '0' && s.[i] <= '9' then begin
        let j = ref i in
        while !j < n && s.[!j] >= '0' && s.[!j] <= '9' do
          incr j
        done;
        if !j - i >= 12 then Buffer.add_string buf "NOW"
        else Buffer.add_string buf (String.sub s i (!j - i));
        go !j
      end
      else begin
        Buffer.add_char buf s.[i];
        go (i + 1)
      end
  in
  go 0;
  Buffer.contents buf

(* Canonicalize one SQL script: decode CAST(x'..' AS TEXT)
   literals, canon_digits their text, re-encode. *)
let canon_script script =
  let marker = "CAST(x'" in
  let n = String.length script and m = String.length marker in
  let buf = Buffer.create n in
  let rec go i =
    if i < n then
      if i + m <= n && String.sub script i m = marker then
        match String.index_from_opt script (i + m) '\'' with
        | Some stop ->
            let decoded =
              Machine_link.hex_bytes (String.sub script (i + m) (stop - i - m))
            in
            Buffer.add_string buf
              (Sqlite_store.sql_text (canon_digits (canon decoded)));
            go (stop + 1 + String.length " AS TEXT)")
        | None ->
            Buffer.add_char buf script.[i];
            go (i + 1)
      else begin
        Buffer.add_char buf script.[i];
        go (i + 1)
      end
  in
  go 0;
  canon_digits (Buffer.contents buf)

let outcome f =
  try f ()
  with
  | Machine_link.Refused -> "raise:Refused"
  | Machine_link.Closed -> "raise:Closed"
  | Machine_link.Mux.Channel_error { code; message; fs_error } ->
      "raise:Channel_error:" ^ string_of_int code ^ ":" ^ esc message ^ ":"
      ^ oj fs_error
  | Failure message -> "raise:Failure:" ^ esc message
  | Invalid_argument message -> "raise:Invalid_argument:" ^ esc message
  | Sys_error message -> "raise:Sys_error:" ^ esc (canon message)
  | Unix.Unix_error (error, _, _) ->
      "raise:Unix_error:" ^ esc (Unix.error_message error)

module M = Machine_link

(* ================= A: constants + crypto ================= *)

let () =
  line
    (Printf.sprintf
       "A1.const pmin=%d pmax=%d wv=%s link=%s ttl=%d deadline=%s maxhs=%d close=%d"
       M.protocol_min M.protocol_max (esc M.worker_version) (esc M.link_path)
       M.invite_ttl_ms (bits M.handshake_deadline_s) M.max_handshakes
       M.close_code);
  line
    (Printf.sprintf
       "A1.frames min=%d max=%d piece=%d maxmsg=%d rekey=%d bulkth=%d maxbuf=%d"
       M.min_frame M.max_frame M.piece_length M.max_message M.rekey_interval
       M.bulk_threshold M.max_buffered_bulk_read);
  line
    (Printf.sprintf
       "A1.mux hdr=%d maxpay=%d ctrlch=%d maxctrl=%d icc=%d dcc=%d dbc=%d pcc=%d rbc=%d rpcc=%d rbp=%d minwin=%d maxch=%d tomb=%d maxwin=%d maxreason=%d"
       M.Mux.header_len M.Mux.max_payload M.Mux.control_channel
       M.Mux.max_control_message M.Mux.initial_control_credit
       M.Mux.default_control_credit M.Mux.default_bulk_credit
       M.Mux.per_channel_bulk_credit M.Mux.relayed_bulk_credit
       M.Mux.relayed_per_channel_bulk_credit M.Mux.relayed_bulk_payload
       M.Mux.min_channel_window M.Mux.max_concurrent_channels
       M.Mux.reset_tombstone_cap M.Mux.max_window M.Mux.max_reason_bytes);
  line
    (Printf.sprintf
       "A1.kinds settings=%d open=%d ack=%d data=%d wu=%d reset=%d goaway=%d fin=%d msgend=%d"
       M.Mux.Kind.settings M.Mux.Kind.open_ M.Mux.Kind.open_ack M.Mux.Kind.data
       M.Mux.Kind.window_update M.Mux.Kind.reset M.Mux.Kind.go_away
       M.Mux.Flag.fin M.Mux.Flag.msg_end);
  line
    (Printf.sprintf
       "A1.resetcodes cancel=%d proto=%d flow=%d unsup=%d io=%d denied=%d super=%d"
       M.Mux.Reset_code.cancel M.Mux.Reset_code.protocol_error
       M.Mux.Reset_code.flow_control M.Mux.Reset_code.unsupported
       M.Mux.Reset_code.io_error M.Mux.Reset_code.denied
       M.Mux.Reset_code.superseded);
  let budgets name (b : M.Mux.budgets) =
    line
      (Printf.sprintf "A1.budgets %s control=%d pty=%d mcp=%d bulk=%d" name
         b.control b.pty b.mcp b.bulk)
  in
  budgets "default" M.Mux.default_budgets;
  budgets "workerd" M.Mux.workerd_budgets;
  List.iter
    (fun (cls, relayed) ->
      line
        (Printf.sprintf "A1.quantum %s relayed=%s q=%d"
           (M.Mux.channel_class_name cls) (b2s relayed)
           (M.Mux.quantum_of_class cls relayed)))
    [
      (M.Mux.Pty, false);
      (M.Mux.Pty, true);
      (M.Mux.Mcp, false);
      (M.Mux.Mcp, true);
      (M.Mux.Forward, false);
      (M.Mux.Forward, true);
      (M.Mux.Bulk, false);
      (M.Mux.Bulk, true);
    ];
  line
    ("A1.classofopen "
    ^ M.Mux.channel_class_name
        (M.Mux.class_of_open
           (M.Mux.Bulk_read { path = "/x"; range = None; initial_credit = 0 })));
  line
    (Printf.sprintf "A1.join prefix=%s max=%d prologue=%s home=%s machine=%s"
       (esc M.Join.prefix) M.Join.max_length (esc M.prologue)
       (esc M.home_label) (esc M.machine_label));
  line
    (Printf.sprintf "A1.noise max=%d tag=%d name=%s" M.Noise.max_message
       M.Noise.tag_length (esc M.Noise.protocol_name))

let byte_range n = String.init n (fun i -> Char.chr (i land 0xff))

let pattern_bytes n seed =
  String.init n (fun i -> Char.chr ((i * 31 + seed * 17 + (i lsr 3)) land 0xff))

let () =
  let cases =
    [
      "";
      "f";
      "fo";
      "foo";
      "foob";
      "fooba";
      "foobar";
      "\xff\xfe\xfd";
      "\x00\x00\x00";
      byte_range 256;
      pattern_bytes 100 7;
      pattern_bytes 1024 3;
    ]
  in
  List.iteri
    (fun i text ->
      line
        (Printf.sprintf "A2.b64url_enc %d %s" i (esc (M.base64url_encode text)));
      line
        (Printf.sprintf "A2.b64url_rt %d %s" i
           (oh (M.base64url_decode (M.base64url_encode text)))))
    cases;
  let dec_cases =
    [
      "";
      "Zg";
      "Zg==";
      "Zm8";
      "Zm9v";
      "Zm9vYg";
      "Zm9vYmE";
      "Zm9vYmFy";
      "A";
      "AB";
      "ABC";
      "AB=C";
      "AB C";
      "####";
      "-_";
      "-_-";
      "____";
      "Zg\n";
      "Zm9v\nYmFy";
      "Zm9vYmFyAAAA";
      "AA";
      "AAA";
      "AAAA";
      "AAAAA";
      "AB";
      "AC";
    ]
  in
  List.iteri
    (fun i text ->
      line
        (Printf.sprintf "A2.b64url_dec %d %s -> %s" i (esc text)
           (oh (M.base64url_decode text))))
    dec_cases;
  List.iteri
    (fun i text ->
      line
        (Printf.sprintf "A3.b64_enc %d %s" i (esc (M.base64_encode text))))
    cases;
  let dec3 =
    [
      "";
      "Zg==";
      "Zg";
      "Z g==";
      "Zg==\n";
      "Zm8=";
      "Zm9v";
      "Zm9vYg==";
      "Zm9vYmE=";
      "####";
      "Z===";
      "Zg==Zg==";
      "Zm9v\r\nYmFy";
      "Zm9v YmFy";
      "AB";
      "ABC";
      "ABCD";
      "ABCDE";
      "+/+/" ;
      "-_";
      "AB=C";
      "\tZm9v";
    ]
  in
  List.iteri
    (fun i text ->
      line
        (Printf.sprintf "A3.b64_dec %d %s -> %s" i (esc text)
           (oh (M.base64_decode text))))
    dec3

let () =
  let sha_cases =
    [
      "";
      "abc";
      "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq";
      String.make 100000 'a';
      pattern_bytes 4096 11;
      String.make 55 'x';
      String.make 56 'x';
      String.make 64 'x';
      String.make 65 'x';
      String.make 119 'x';
      String.make 120 'x';
    ]
  in
  List.iteri
    (fun i text ->
      line (Printf.sprintf "A4.sha256 %d %s" i (hex (M.sha256 text))))
    sha_cases;
  let hmac_cases =
    [
      (String.make 20 '\x0b', "Hi There");
      ("Jefe", "what do ya want for nothing?");
      (String.make 20 '\xaa', String.make 50 '\xdd');
      (String.make 131 '\xaa', "Test Using Larger Than Block-Size Key - Hash Key First");
      ("", "");
      ("key", "");
      ("", "message");
      (String.make 64 '\x0c', "Test With Truncation");
      (String.make 65 'k', "long key");
      (pattern_bytes 100 5, pattern_bytes 200 9);
    ]
  in
  List.iteri
    (fun i (key, message) ->
      line
        (Printf.sprintf "A4.hmac %d %s" i (hex (M.hmac_sha256 ~key message))))
    hmac_cases;
  let ct_cases =
    [
      ("", "");
      ("a", "a");
      ("a", "b");
      ("abc", "abc");
      ("abc", "abd");
      ("abc", "abcd");
      ("abcd", "abc");
      ("\x00\xff", "\x00\xff");
      ("\x00\xff", "\x00\xfe");
      (pattern_bytes 64 1, pattern_bytes 64 1);
      (pattern_bytes 64 1, pattern_bytes 64 2);
    ]
  in
  List.iteri
    (fun i (a, b) ->
      line (Printf.sprintf "A5.ct %d %s" i (b2s (M.constant_time_equal a b))))
    ct_cases;
  let sha1_cases =
    [
      "";
      "abc";
      "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq";
      "The quick brown fox jumps over the lazy dog";
      String.make 55 'y';
      String.make 56 'y';
      String.make 64 'y';
      String.make 1000 'z';
      pattern_bytes 777 4;
    ]
  in
  List.iteri
    (fun i text -> line (Printf.sprintf "A6.sha1 %d %s" i (hex (M.sha1 text))))
    sha1_cases;
  List.iteri
    (fun i key ->
      line (Printf.sprintf "A7.wsaccept %d %s" i (esc (M.ws_accept_key key))))
    [ "dGhlIHNhbXBsZSBub25jZQ=="; ""; "x"; "AAAAAAAAAAAAAAAAAAAAAA==" ];
  List.iteri
    (fun i text ->
      line
        (Printf.sprintf "A8.hex %d %s" i
           (outcome (fun () -> hex (M.hex_bytes text)))))
    [ ""; "00ff10"; "0"; "000"; "zz"; "0g"; "FF"; "abcdef"; "abcde";
      "_1"; "1_"; "__"; "+1"; " 1"; "1 " ]

let () =
  (* AES-GCM *)
  let enc key nonce ad pt = M.aes_gcm_encrypt ~key ~nonce ~ad pt in
  let dec key nonce ad ct = M.aes_gcm_decrypt ~key ~nonce ~ad ct in
  let z32 = String.make 32 '\000' and z12 = String.make 12 '\000' in
  line ("A9.gcm1 " ^ hex (enc z32 z12 "" ""));
  line ("A9.gcm2 " ^ hex (enc z32 z12 "" (String.make 16 '\000')));
  let key1 = unhex "feffe9928665731c6d6a8f9467308308feffe9928665731c6d6a8f9467308308" in
  let nonce1 = unhex "cafebabefacedbaddecaf888" in
  let pt1 =
    unhex
      "d9313225f88406e5a55909c5aff5269a86a7a9531534f7da2e4c303d8a318a721c3c0c95956809532fcf0e2449a6b525b16aedf5aa0de657ba637b39"
  in
  let ad1 = unhex "feedfacedeadbeeffeedfacedeadbeefabaddad2" in
  line ("A9.gcm3 " ^ hex (enc key1 nonce1 ad1 pt1));
  line ("A9.gcm3dec " ^ oh (dec key1 nonce1 ad1 (enc key1 nonce1 ad1 pt1)));
  let lengths = [ 0; 1; 15; 16; 17; 31; 32; 33; 63; 64; 65; 100; 255; 1000 ] in
  List.iteri
    (fun i n ->
      let pt = pattern_bytes n (i + 1) in
      let ad = pattern_bytes (i * 3) 2 in
      let ct = enc (pattern_bytes 32 8) (pattern_bytes 12 9) ad pt in
      line (Printf.sprintf "A9.gcmrt %d %s" i (hex ct));
      line
        (Printf.sprintf "A9.gcmdec %d %s" i
           (oh (dec (pattern_bytes 32 8) (pattern_bytes 12 9) ad ct))))
    lengths;
  let base_ct = enc (String.make 32 '\001') (String.make 12 '\002') "ad" "hello machine" in
  let flip s i =
    let b = Bytes.of_string s in
    Bytes.set b i (Char.chr (Char.code (Bytes.get b i) lxor 1));
    Bytes.to_string b
  in
  line ("A9.tamper_ct " ^ oh (dec (String.make 32 '\001') (String.make 12 '\002') "ad" (flip base_ct 0)));
  line ("A9.tamper_tag " ^ oh (dec (String.make 32 '\001') (String.make 12 '\002') "ad" (flip base_ct (String.length base_ct - 1))));
  line ("A9.tamper_ad " ^ oh (dec (String.make 32 '\001') (String.make 12 '\002') "ae" base_ct));
  line ("A9.tamper_key " ^ oh (dec (String.make 32 '\003') (String.make 12 '\002') "ad" base_ct));
  line ("A9.tamper_nonce " ^ oh (dec (String.make 32 '\001') (String.make 12 '\003') "ad" base_ct));
  line ("A9.trunc15 " ^ oh (dec z32 z12 "" (String.make 15 '\000')));
  line ("A9.trunc16 " ^ oh (dec z32 z12 "" (String.make 16 '\000')));
  line ("A9.trunc0 " ^ oh (dec z32 z12 "" ""));
  line ("A9.append " ^ oh (dec (String.make 32 '\001') (String.make 12 '\002') "ad" (base_ct ^ "x")));
  (* gf_mul + round keys + block + ghash direct *)
  List.iter
    (fun a ->
      List.iter
        (fun b ->
          line (Printf.sprintf "A9.gf %d %d %d" a b (M.gf_mul a b)))
        [ 0; 1; 2; 3; 0x0e; 0x53; 0xff ])
    [ 0; 1; 2; 3; 0x57; 0x83; 0xff ];
  let rk = M.aes256_round_keys (unhex "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f") in
  line
    (Printf.sprintf "A9.rk %d %d %d %d" rk.(0) rk.(8) rk.(30) rk.(59));
  line
    ("A9.block "
    ^ hex
        (M.aes256_encrypt_block rk
           (unhex "00112233445566778899aabbccddeeff")));
  line
    ("A9.ghashmul "
    ^ hex
        (M.ghash_mul
           (unhex "66e94bd4ef8a2c3b884cfa59ca342b2e")
           (unhex "66e94bd4ef8a2c3b884cfa59ca342b2e")));
  line
    ("A9.ghash "
    ^ hex (M.ghash (unhex "66e94bd4ef8a2c3b884cfa59ca342b2e") (pattern_bytes 40 6)));
  line ("A9.ghash0 " ^ hex (M.ghash (unhex "66e94bd4ef8a2c3b884cfa59ca342b2e") ""));
  line ("A9.xor " ^ hex (M.xor_bytes "\xff\x00\x0f" "\x0f\xf0\xff"))

let () =
  (* X25519 *)
  let alice_priv = unhex "77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a" in
  let bob_priv = unhex "5dab087eb51a31f3c0b5d2e17a5d1a2b3c4d5e6f708192a3b4c5d6e7f8091a2b3" in
  let show_pair name pair =
    match pair with
    | None -> line (name ^ " -")
    | Some (p : M.key_pair) ->
        line (name ^ " pub=" ^ hex p.public_key ^ " priv=" ^ hex p.private_key)
  in
  show_pair "A10.alice" (M.x25519_key_pair alice_priv);
  show_pair "A10.bob" (M.x25519_key_pair bob_priv);
  line
    ("A10.shared "
    ^ oh
        (M.x25519_shared ~private_key:alice_priv
           ~public_key:
             (unhex "de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f")));
  line
    ("A10.shared2 "
    ^ oh
        (M.x25519_shared ~private_key:bob_priv
           ~public_key:
             (unhex "8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a")));
  line ("A10.rfc1 " ^ oh (M.x25519_shared ~private_key:(unhex "a546e36bf0527c9d3b16154b82465edd62144c0ac1fc5a18506a2244ba449ac4") ~public_key:(unhex "e6db6867583030db3594c1a424b15f7c726624ec26b3353b10a903a6d0ab1c4c")));
  line ("A10.rfc2 " ^ oh (M.x25519_shared ~private_key:(unhex "4b66e9d4d1b4673c5ad22691957d6af5c11b6421e0ea01d42ca4a5e1a5a3a5a5") ~public_key:(unhex "e5210f12786811d3f4b7959d0538ae2c31dbb30afb618551d8c1a5a5a5a5a5a5a")));
  (* iterated: k=u=09..; after 1 and 1000 *)
  let k = ref (unhex "0900000000000000000000000000000000000000000000000000000000000000") in
  let u = ref !k in
  for i = 1 to 1000 do
    let next =
      match M.x25519_shared ~private_key:!k ~public_key:!u with
      | Some s -> s
      | None -> String.make 32 '\000'
    in
    u := !k;
    k := next;
    if i = 1 || i = 1000 then
      line (Printf.sprintf "A10.iter %d %s" i (hex !k))
  done;
  (* low-order / bad inputs *)
  let zeros = String.make 32 '\000' in
  line ("A10.low0 " ^ oh (M.x25519_shared ~private_key:alice_priv ~public_key:zeros));
  line ("A10.low1 " ^ oh (M.x25519_shared ~private_key:alice_priv ~public_key:(unhex "0100000000000000000000000000000000000000000000000000000000000000")));
  line ("A10.loword " ^ oh (M.x25519_shared ~private_key:alice_priv ~public_key:(unhex "e0eb7a7c3b41b8ae1656e3faf19fc46adab61c0a8a8a8a8a8a8a8a8a8a8a8a8a8")));
  line ("A10.badlen1 " ^ oh (M.x25519_shared ~private_key:(String.make 31 'a') ~public_key:alice_priv));
  line ("A10.badlen2 " ^ oh (M.x25519_shared ~private_key:alice_priv ~public_key:(String.make 33 'a')));
  show_pair "A10.badpair" (M.x25519_key_pair (String.make 31 'a'));
  show_pair "A10.badpair0" (M.x25519_key_pair "");
  show_pair "A10.zeropair" (M.x25519_key_pair zeros)

let () =
  (* Ed25519 via openssl in the oracle; pure RFC 8032 in SLA *)
  let show_id name seed =
    match M.identity_of_seed seed with
    | None ->
        line (name ^ " -");
        None
    | Some (id : M.identity) ->
        line (name ^ " pub=" ^ hex id.public_key ^ " seed=" ^ hex id.seed);
        Some id
  in
  let vec seed_hex msg_hex =
    let seed = unhex seed_hex in
    match M.identity_of_seed seed with
    | None -> line "A11.vec -"
    | Some id ->
        let msg = unhex msg_hex in
        let sig_ = M.identity_sign id msg in
        line
          (Printf.sprintf "A11.vec pub=%s sig=%s verify=%s" (hex id.public_key)
             (oh sig_)
             (match sig_ with
              | Some s -> b2s (M.identity_verify ~public_key:id.public_key msg s)
              | None -> "-"))
  in
  vec "9d61b19deffebc3a642a5b6a9b7f6f0c1a2b3c4d5e6f708192a3b4c5d6e7f8091" "";
  vec "4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb" "72";
  vec "c5aa8df43f9f837bedb7442f31dcb7b166d38535076f094b85ce3a2e0b4458f7" "af82";
  vec "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f" "68656c6c6f";
  let seed = pattern_bytes 32 42 in
  let id =
    match show_id "A11.main" seed with Some id -> id | None -> assert false
  in
  let msgs = [ ""; "a"; "message"; pattern_bytes 1000 3; String.make 32 '\000' ] in
  List.iteri
    (fun i msg ->
      let sig_ = M.identity_sign id msg in
      line (Printf.sprintf "A11.sign %d %s" i (oh sig_));
      (match sig_ with
       | Some s ->
           line
             (Printf.sprintf "A11.verify %d %s" i
                (b2s (M.identity_verify ~public_key:id.public_key msg s)));
           line
             (Printf.sprintf "A11.verify_badmsg %d %s" i
                (b2s (M.identity_verify ~public_key:id.public_key (msg ^ "x") s)))
       | None -> ()))
    msgs;
  (* determinism *)
  line
    ("A11.det "
    ^ b2s (M.identity_sign id "message" = M.identity_sign id "message"));
  let sig_ = match M.identity_sign id "message" with Some s -> s | None -> "" in
  let flip s i =
    let b = Bytes.of_string s in
    Bytes.set b i (Char.chr (Char.code (Bytes.get b i) lxor 1));
    Bytes.to_string b
  in
  let verify pub msg s = b2s (M.identity_verify ~public_key:pub msg s) in
  line ("A11.flip_r " ^ verify id.public_key "message" (flip sig_ 0));
  line ("A11.flip_s " ^ verify id.public_key "message" (flip sig_ 63));
  line ("A11.flip_pub " ^ verify (flip id.public_key 0) "message" sig_);
  line ("A11.short_sig " ^ verify id.public_key "message" (String.sub sig_ 0 63));
  line ("A11.long_sig " ^ verify id.public_key "message" (sig_ ^ "x"));
  line ("A11.short_pub " ^ verify (String.sub id.public_key 0 31) "message" sig_);
  (* S + L malleability: S' = S + L (mod 2^256), R unchanged *)
  let l_bytes =
    unhex "edd3f55c1a631258d69cf7a2def9de1400000000000000000000000000000010"
  in
  let add_le a b =
    let out = Bytes.make 32 '\000' in
    let carry = ref 0 in
    for i = 0 to 31 do
      let v = Char.code a.[i] + Char.code b.[i] + !carry in
      Bytes.set out i (Char.chr (v land 0xff));
      carry := v lsr 8
    done;
    Bytes.to_string out
  in
  let s_part = String.sub sig_ 32 32 in
  let sig_plus_l = String.sub sig_ 0 32 ^ add_le s_part l_bytes in
  line ("A11.s_plus_l " ^ verify id.public_key "message" sig_plus_l);
  let sig_s_l = String.sub sig_ 0 32 ^ l_bytes in
  line ("A11.s_eq_l " ^ verify id.public_key "message" sig_s_l);
  let sig_s_max =
    String.sub sig_ 0 32 ^ String.make 32 '\xff'
  in
  line ("A11.s_max " ^ verify id.public_key "message" sig_s_max);
  (* small-order / special public keys with the valid signature *)
  let special_pubs =
    [
      ("identity", unhex "0100000000000000000000000000000000000000000000000000000000000000");
      ("order2", unhex "ecffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f");
      ("order4a", unhex "0000000000000000000000000000000000000000000000000000000000000000");
      ("order4b", unhex "0000000000000000000000000000000000000000000000000000000000000080");
      ("noncanon_p", unhex "edffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f");
      ("noncanon_p1", unhex "eeffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f");
      ("y_max", unhex "ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f");
      ("y_max_sign", unhex "ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff");
    ]
  in
  List.iter
    (fun (name, pub) ->
      line ("A11.special_pub_" ^ name ^ " " ^ verify pub "message" sig_))
    special_pubs;
  (* special R encodings with valid S *)
  List.iter
    (fun (name, r) ->
      line
        ("A11.special_r_" ^ name ^ " "
        ^ verify id.public_key "message" (r ^ s_part)))
    special_pubs;
  (* A negated (sign bit flip on pub) *)
  line ("A11.neg_pub " ^ verify (flip id.public_key 31) "message" sig_);
  (* Crafted equations distinguishing verify semantics:
     B = base point encoding; identity A makes [S]B = R + [H]A
     hold whenever R = [S]B (cofactorless, no small-order check). *)
  let b_enc =
    unhex "5866666666666666666666666666666666666666666666666666666666666666"
  in
  let s_one = unhex "0100000000000000000000000000000000000000000000000000000000000000" in
  let s_zero = String.make 32 '\000' in
  let identity_enc =
    unhex "0100000000000000000000000000000000000000000000000000000000000000"
  in
  let identity_sign1 =
    unhex "0100000000000000000000000000000000000000000000000000000000000080"
  in
  let noncanon_identity =
    unhex "eeffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f"
  in
  line
    ("A11.craft_idA "
    ^ verify identity_enc "message" (b_enc ^ s_one));
  line
    ("A11.craft_idA_s0 "
    ^ verify identity_enc "message" (identity_enc ^ s_zero));
  line
    ("A11.craft_idA_sign1 "
    ^ verify identity_sign1 "message" (b_enc ^ s_one));
  line
    ("A11.craft_noncanonA "
    ^ verify noncanon_identity "message" (b_enc ^ s_one));
  line
    ("A11.craft_idA_badS "
    ^ verify identity_enc "message" (b_enc ^ s_zero));
  (* R = identity (x=0, sign 0) with valid A and S from a real
     signature over the same message: equation must fail *)
  line
    ("A11.craft_idR " ^ verify id.public_key "message" (identity_enc ^ s_part));
  (* R with y=0 (order-4 encodings) + S=0, A=identity:
     [0]B = identity; R + [H]A = R != identity *)
  line
    ("A11.craft_r_y0 "
    ^ verify identity_enc "message"
        (unhex "0000000000000000000000000000000000000000000000000000000000000000"
         ^ s_zero));
  (* empty-message sign/verify through the openssl file path *)
  line ("A11.sign_empty " ^ oh (M.identity_sign id ""));
  line
    ("A11.craft_empty_msg "
    ^ verify identity_enc "" (b_enc ^ s_one));
  line
    ("A11.verify_empty_real "
    ^ verify id.public_key "" sig_);
  (* identity_of_seed bad lengths *)
  ignore (show_id "A11.badseed31" (String.make 31 'a'));
  ignore (show_id "A11.badseed33" (String.make 33 'a'));
  ignore (show_id "A11.badseed0" "");
  (* sign with crafted identity records (seed/pub mismatch): sign uses seed *)
  let crafted : M.identity = { seed; public_key = String.make 32 '\007' } in
  line ("A11.crafted_sign " ^ oh (M.identity_sign crafted "message"));
  (* random_bytes shape *)
  List.iter
    (fun n ->
      line
        (Printf.sprintf "A12.rand %d len=%d" n
           (String.length (M.random_bytes n))))
    [ 0; 1; 32; 100 ];
  line
    ("A12.rand_distinct "
    ^ b2s (M.random_bytes 32 <> M.random_bytes 32))
