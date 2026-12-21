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
  | Division_by_zero -> "raise:Division_by_zero"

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

(* ================= B: Join ================= *)

let join_value home secret expires reach : M.Join.value =
  { M.Join.home; secret; expires; reach }

let show_join name text =
  match M.Join.decode text with
  | None -> line (name ^ " -")
  | Some v ->
      line
        (Printf.sprintf "%s home=%s secret=%s expires=%d reach=%s" name
           (hex v.M.Join.home) (hex v.M.Join.secret) v.M.Join.expires
           (jshow (Json.Array v.M.Join.reach)))

let () =
  let home = pattern_bytes 32 21 in
  let secret = pattern_bytes 32 22 in
  let reach_url =
    Json.Object
      [ ("type", Json.String "url"); ("url", Json.String "ws://127.0.0.1:4096/x") ]
  in
  let reach_iroh =
    Json.Object [ ("type", Json.String "iroh"); ("id", Json.String "abc") ]
  in
  let cases =
    [
      (1700000000000, []);
      (0, []);
      (1, [ reach_url ]);
      (9999999999999, [ reach_url; reach_iroh ]);
      (42, [ Json.String "junk" ]);
      (42, [ Json.Object [ ("type", Json.String "url") ] ]);
      (42, [ Json.Object [ ("type", Json.String "other"); ("url", Json.String "u") ] ]);
      (42, [ Json.Object [ ("type", Json.String "url"); ("url", Json.Number "3") ] ]);
      (42, [ reach_iroh; reach_url; Json.Null; Json.Number "1" ]);
      (42, [ Json.Object [ ("type", Json.Number "1") ] ]);
    ]
  in
  List.iteri
    (fun i (expires, reach) ->
      let text = M.Join.encode (join_value home secret expires reach) in
      line (Printf.sprintf "B1.encode %d %s" i (esc text));
      line
        (Printf.sprintf "B1.enclen %d %d %d" i
           (M.Join.encoded_length ~reach ~expires) (String.length text));
      show_join (Printf.sprintf "B1.decode %d" i) text)
    cases;
  let good = M.Join.encode (join_value home secret 1700000000000 [ reach_url ]) in
  let junk =
    [
      "";
      "ocjoin_";
      "ocjoin";
      "x" ^ good;
      good ^ "A";
      String.sub good 0 (String.length good - 1);
      "ocjoin_" ^ String.make 4089 'A';
      "ocjoin_" ^ String.make 4090 'A';
      "ocjoin_####";
      "ocjoin_Zg==";
      "ocjoin_" ^ M.base64url_encode "not json";
      "ocjoin_" ^ M.base64url_encode "{}";
      "ocjoin_" ^ M.base64url_encode "[]";
      "ocjoin_" ^ M.base64url_encode "{\"v\":1}";
    ]
  in
  List.iteri
    (fun i text -> show_join (Printf.sprintf "B2.junk %d" i) text)
    junk;
  (* hand-crafted wire variants *)
  let craft fields =
    "ocjoin_" ^ M.base64url_encode (Json.to_string (Json.Object fields))
  in
  let b64 = M.base64url_encode in
  let base_fields =
    [
      ("v", Json.Number "1");
      ("home", Json.String (b64 home));
      ("secret", Json.String (b64 secret));
      ("expires", Json.Number "1700000000000");
      ("reach", Json.Array [ reach_url ]);
    ]
  in
  let variants =
    [
      ("v2", List.map (fun (k, v) -> if k = "v" then (k, Json.Number "2") else (k, v)) base_fields);
      ("vstr", List.map (fun (k, v) -> if k = "v" then (k, Json.String "1") else (k, v)) base_fields);
      ("vfloat", List.map (fun (k, v) -> if k = "v" then (k, Json.Number "1.0") else (k, v)) base_fields);
      ("nov", List.filter (fun (k, _) -> k <> "v") base_fields);
      ("home31", List.map (fun (k, v) -> if k = "home" then (k, Json.String (b64 (String.make 31 'a'))) else (k, v)) base_fields);
      ("home33", List.map (fun (k, v) -> if k = "home" then (k, Json.String (b64 (String.make 33 'a'))) else (k, v)) base_fields);
      ("homebadb64", List.map (fun (k, v) -> if k = "home" then (k, Json.String "####") else (k, v)) base_fields);
      ("homenum", List.map (fun (k, v) -> if k = "home" then (k, Json.Number "3") else (k, v)) base_fields);
      ("expneg", List.map (fun (k, v) -> if k = "expires" then (k, Json.Number "-1") else (k, v)) base_fields);
      ("expfrac", List.map (fun (k, v) -> if k = "expires" then (k, Json.Number "1.5") else (k, v)) base_fields);
      ("expstr", List.map (fun (k, v) -> if k = "expires" then (k, Json.String "1700000000000") else (k, v)) base_fields);
      ("expe3", List.map (fun (k, v) -> if k = "expires" then (k, Json.Number "1e3") else (k, v)) base_fields);
      ("expneg0", List.map (fun (k, v) -> if k = "expires" then (k, Json.Number "-0") else (k, v)) base_fields);
      ("expbig", List.map (fun (k, v) -> if k = "expires" then (k, Json.Number "9007199254740993") else (k, v)) base_fields);
      ("expmax", List.map (fun (k, v) -> if k = "expires" then (k, Json.Number "9007199254740991") else (k, v)) base_fields);
      ("reachobj", List.map (fun (k, v) -> if k = "reach" then (k, Json.Object []) else (k, v)) base_fields);
      ("noreach", List.filter (fun (k, _) -> k <> "reach") base_fields);
      ("extra", base_fields @ [ ("zzz", Json.Bool true) ]);
      ("dupv", ("v", Json.Number "2") :: base_fields);
    ]
  in
  List.iter (fun (name, fields) -> show_join ("B2." ^ name) (craft fields)) variants;
  (* non-canonical base64url: encode then mutate a trailing char
     to an alias that decodes the same when possible *)
  let raw = Json.to_string (Json.Object base_fields) in
  let enc = b64 raw in
  let mutated =
    let b = Bytes.of_string enc in
    let last = Bytes.length b - 1 in
    Bytes.set b last (if Bytes.get b last = 'A' then 'B' else 'A');
    Bytes.to_string b
  in
  show_join "B2.mutated" ("ocjoin_" ^ mutated);
  (* encoded_length digit boundaries *)
  List.iter
    (fun expires ->
      line
        (Printf.sprintf "B3.enclen %d %d" expires
           (M.Join.encoded_length ~reach:[] ~expires)))
    [ 0; 9; 10; 99; 100; 999999999; 1000000000; 1700000000000 ]

(* ================= C: Noise ================= *)

let noise_fail = function
  | M.Noise.Wrong_step -> "Wrong_step"
  | M.Noise.Bad_message -> "Bad_message"
  | M.Noise.Too_long -> "Too_long"
  | M.Noise.Bad_key -> "Bad_key"
  | M.Noise.Bad_nonce -> "Bad_nonce"

let nres = function Ok v -> "ok:" ^ hex v | Error e -> "err:" ^ noise_fail e
let nres_unit = function Ok () -> "ok" | Error e -> "err:" ^ noise_fail e

let () =
  let key = pattern_bytes 32 31 in
  (* cipher_state without key *)
  let st = M.Noise.cipher_state None in
  line ("C1.nokey_enc " ^ nres (M.Noise.cipher_encrypt st "ad" "hello"));
  line ("C1.nokey_dec " ^ nres (M.Noise.cipher_decrypt st "ad" "hello"));
  line
    (Printf.sprintf "C1.nokey_state nonce=%Ld failed=%s" st.M.Noise.nonce
       (b2s st.M.Noise.failed));
  M.Noise.cipher_rekey st;
  line ("C1.nokey_rekey " ^ nres (M.Noise.cipher_encrypt st "" "x"));
  (* with key *)
  let st2 = M.Noise.cipher_state (Some key) in
  let ct1 = M.Noise.cipher_encrypt st2 "ad" "hello" in
  line ("C1.enc1 " ^ nres ct1);
  line ("C1.enc2 " ^ nres (M.Noise.cipher_encrypt st2 "ad" "hello"));
  line
    (Printf.sprintf "C1.state nonce=%Ld failed=%s" st2.M.Noise.nonce
       (b2s st2.M.Noise.failed));
  let st3 = M.Noise.cipher_state (Some key) in
  (match ct1 with
   | Ok ct -> line ("C1.dec1 " ^ nres (M.Noise.cipher_decrypt st3 "ad" ct))
   | Error _ -> ());
  line
    ("C1.dec_badad "
    ^ nres
        (M.Noise.cipher_decrypt (M.Noise.cipher_state (Some key)) "ae"
           (match ct1 with Ok ct -> ct | Error _ -> "")));
  let st4 = M.Noise.cipher_state (Some key) in
  line ("C1.dec_garbage " ^ nres (M.Noise.cipher_decrypt st4 "" (String.make 20 '\007')));
  line
    (Printf.sprintf "C1.after_fail nonce=%Ld failed=%s enc=%s" st4.M.Noise.nonce
       (b2s st4.M.Noise.failed)
       (nres (M.Noise.cipher_encrypt st4 "" "x")));
  (* too long *)
  let st5 = M.Noise.cipher_state (Some key) in
  line ("C1.enc_max " ^ nres (M.Noise.cipher_encrypt st5 "" (String.make 65519 'a')));
  let st6 = M.Noise.cipher_state (Some key) in
  line ("C1.enc_toolong " ^ nres (M.Noise.cipher_encrypt st6 "" (String.make 65520 'a')));
  line
    (Printf.sprintf "C1.toolong_state nonce=%Ld failed=%s next=%s" st6.M.Noise.nonce
       (b2s st6.M.Noise.failed)
       (nres (M.Noise.cipher_encrypt st6 "" "x")));
  let st7 = M.Noise.cipher_state (Some key) in
  line ("C1.dec_toolong " ^ nres (M.Noise.cipher_decrypt st7 "" (String.make 65536 'a')));
  line
    (Printf.sprintf "C1.dec_toolong_state nonce=%Ld failed=%s" st7.M.Noise.nonce
       (b2s st7.M.Noise.failed));
  let st8 = M.Noise.cipher_state (Some key) in
  line ("C1.dec_maxlen " ^ nres (M.Noise.cipher_decrypt st8 "" (String.make 65535 'a')));
  (* nonce extremes *)
  let st9 = M.Noise.cipher_state (Some key) in
  st9.M.Noise.nonce <- Int64.min_int;
  line ("C1.nonce_min " ^ nres (M.Noise.cipher_encrypt st9 "" "x"));
  let st10 = M.Noise.cipher_state (Some key) in
  st10.M.Noise.nonce <- Int64.max_int;
  line ("C1.nonce_max " ^ nres (M.Noise.cipher_encrypt st10 "" "x"));
  line
    (Printf.sprintf "C1.nonce_max_state nonce=%Ld next=%s" st10.M.Noise.nonce
       (nres (M.Noise.cipher_encrypt st10 "" "x")));
  let st11 = M.Noise.cipher_state (Some key) in
  st11.M.Noise.nonce <- -2L;
  line ("C1.nonce_neg2 " ^ nres (M.Noise.cipher_encrypt st11 "" "x"));
  line
    (Printf.sprintf "C1.nonce_neg2_state nonce=%Ld" st11.M.Noise.nonce);
  (* rekey *)
  let st12 = M.Noise.cipher_state (Some key) in
  ignore (M.Noise.cipher_encrypt st12 "" "before");
  M.Noise.cipher_rekey st12;
  line
    (Printf.sprintf "C1.rekey key=%s nonce=%Ld enc=%s"
       (match st12.M.Noise.key with Some k -> hex k | None -> "-")
       st12.M.Noise.nonce
       (nres (M.Noise.cipher_encrypt st12 "" "after")));
  (* hkdf *)
  let o1, o2 = M.Noise.hkdf (pattern_bytes 32 1) (pattern_bytes 32 2) in
  line (Printf.sprintf "C2.hkdf %s %s" (hex o1) (hex o2));
  let o1, o2 = M.Noise.hkdf "" "" in
  line (Printf.sprintf "C2.hkdf_empty %s %s" (hex o1) (hex o2));
  (* transport snapshot/restore *)
  let snap_ok =
    {
      M.Noise.send_key = pattern_bytes 32 41;
      send_nonce = 5L;
      receive_key = pattern_bytes 32 42;
      receive_nonce = 7L;
    }
  in
  (match M.Noise.restore_transport snap_ok with
   | Error e -> line ("C3.restore_ok err:" ^ noise_fail e)
   | Ok transport ->
       line ("C3.restore_enc " ^ nres (M.Noise.transport_encrypt transport "ping"));
       (match M.Noise.transport_snapshot transport with
        | Ok snap ->
            line
              (Printf.sprintf "C3.snapshot sk=%s sn=%Ld rk=%s rn=%Ld"
                 (hex snap.M.Noise.send_key) snap.M.Noise.send_nonce
                 (hex snap.M.Noise.receive_key) snap.M.Noise.receive_nonce)
        | Error e -> line ("C3.snapshot err:" ^ noise_fail e)));
  let restore_case name snap =
    match M.Noise.restore_transport snap with
    | Ok _ -> line (name ^ " ok")
    | Error e -> line (name ^ " err:" ^ noise_fail e)
  in
  restore_case "C3.restore_badsk"
    { snap_ok with M.Noise.send_key = String.make 31 'a' };
  restore_case "C3.restore_badrk"
    { snap_ok with M.Noise.receive_key = String.make 33 'a' };
  restore_case "C3.restore_negsn" { snap_ok with M.Noise.send_nonce = -1L };
  restore_case "C3.restore_negrn" { snap_ok with M.Noise.receive_nonce = -5L };
  restore_case "C3.restore_maxn"
    { snap_ok with M.Noise.send_nonce = Int64.max_int };
  (* snapshot failures *)
  let t_failed =
    match M.Noise.restore_transport snap_ok with Ok t -> t | Error _ -> assert false
  in
  ignore (M.Noise.transport_decrypt t_failed (String.make 20 '\003'));
  (match M.Noise.transport_snapshot t_failed with
   | Ok _ -> line "C3.snapshot_failed ok"
   | Error e -> line ("C3.snapshot_failed err:" ^ noise_fail e));
  let t_neg =
    match M.Noise.restore_transport snap_ok with Ok t -> t | Error _ -> assert false
  in
  t_neg.M.Noise.send_state.M.Noise.nonce <- -1L;
  (match M.Noise.transport_snapshot t_neg with
   | Ok _ -> line "C3.snapshot_negnonce ok"
   | Error e -> line ("C3.snapshot_negnonce err:" ^ noise_fail e));
  let t_nokey =
    {
      M.Noise.send_state = M.Noise.cipher_state None;
      receive_state = M.Noise.cipher_state (Some key);
    }
  in
  (match M.Noise.transport_snapshot t_nokey with
   | Ok _ -> line "C3.snapshot_nokey ok"
   | Error e -> line ("C3.snapshot_nokey err:" ^ noise_fail e));
  (* transport rekey both directions *)
  let ta =
    match M.Noise.restore_transport snap_ok with Ok t -> t | Error _ -> assert false
  in
  M.Noise.transport_rekey_send ta;
  M.Noise.transport_rekey_receive ta;
  (match M.Noise.transport_snapshot ta with
   | Ok snap ->
       line
         (Printf.sprintf "C3.rekeyed sk=%s rk=%s" (hex snap.M.Noise.send_key)
            (hex snap.M.Noise.receive_key))
   | Error e -> line ("C3.rekeyed err:" ^ noise_fail e))

let fixed_pair seed =
  match M.x25519_key_pair (pattern_bytes 32 seed) with
  | Some p -> p
  | None -> assert false

let () =
  let i_static = fixed_pair 51 in
  let i_eph = fixed_pair 52 in
  let r_static = fixed_pair 53 in
  let r_eph = fixed_pair 54 in
  let create initiator static ephemeral =
    M.Noise.handshake_create ~initiator ~prologue:M.prologue ~static
      ?ephemeral ()
  in
  let hs_i =
    match create true i_static (Some i_eph) with Ok h -> h | Error _ -> assert false
  in
  let hs_r =
    match create false r_static (Some r_eph) with Ok h -> h | Error _ -> assert false
  in
  line ("C4.hash_i0 " ^ oh (M.Noise.hash hs_i));
  line ("C4.hash_r0 " ^ oh (M.Noise.hash hs_r));
  line ("C4.read_first_i " ^ nres (M.Noise.read hs_i "x"));
  line ("C4.write_first_r " ^ nres (M.Noise.write hs_r "x"));
  (* fresh pair for the clean run (failed flags stick) *)
  let hs_i =
    match create true i_static (Some i_eph) with Ok h -> h | Error _ -> assert false
  in
  let hs_r =
    match create false r_static (Some r_eph) with Ok h -> h | Error _ -> assert false
  in
  let msg1 = M.Noise.write hs_i "payload-one" in
  line ("C4.msg1 " ^ nres msg1);
  line ("C4.write_twice " ^ nres (M.Noise.write hs_i "again"));
  let hs_i =
    match create true i_static (Some i_eph) with Ok h -> h | Error _ -> assert false
  in
  let msg1 = match M.Noise.write hs_i "payload-one" with Ok m -> m | Error _ -> "" in
  line ("C4.msg1b " ^ hex msg1);
  line ("C4.read1 " ^ nres (M.Noise.read hs_r msg1));
  line ("C4.remote_eph_r " ^ oh hs_r.M.Noise.remote_ephemeral);
  line ("C4.hash_r1 " ^ oh (M.Noise.hash hs_r));
  let msg2 = M.Noise.write hs_r "payload-two" in
  line ("C4.msg2 " ^ nres msg2);
  let msg2 = match msg2 with Ok m -> m | Error _ -> "" in
  line ("C4.read2 " ^ nres (M.Noise.read hs_i msg2));
  line ("C4.remote_static_i " ^ oh (M.Noise.remote_static hs_i));
  line ("C4.hash_i2 " ^ oh (M.Noise.hash hs_i));
  let msg3 = M.Noise.write hs_i "payload-three" in
  line ("C4.msg3 " ^ nres msg3);
  let msg3 = match msg3 with Ok m -> m | Error _ -> "" in
  line ("C4.read3 " ^ nres (M.Noise.read hs_r msg3));
  line ("C4.remote_static_r " ^ oh (M.Noise.remote_static hs_r));
  line ("C4.hash_r3 " ^ oh (M.Noise.hash hs_r));
  line ("C4.hash_i3 " ^ oh (M.Noise.hash hs_i));
  (match (M.Noise.split hs_i, M.Noise.split hs_r) with
   | Ok ti, Ok tr ->
       line ("C4.split_ok 1");
       let ct = M.Noise.transport_encrypt ti "transport-hello" in
       line ("C4.tenc " ^ nres ct);
       (match ct with
        | Ok ct -> line ("C4.tdec " ^ nres (M.Noise.transport_decrypt tr ct))
        | Error _ -> ());
       let ct2 = M.Noise.transport_encrypt tr "reply" in
       (match ct2 with
        | Ok ct -> line ("C4.tdec2 " ^ nres (M.Noise.transport_decrypt ti ct))
        | Error _ -> ())
   | _ -> line "C4.split_ok 0");
  (match M.Noise.split hs_i with
   | Ok _ -> line "C4.split_twice ok"
   | Error e -> line ("C4.split_twice err:" ^ noise_fail e));
  line ("C4.write_after " ^ nres (M.Noise.write hs_i "late"));
  line ("C4.read_after " ^ nres (M.Noise.read hs_r "late"));
  (* create failures *)
  let bad_static = { i_static with M.private_key = String.make 31 'a' } in
  (match create true bad_static (Some i_eph) with
   | Ok _ -> line "C5.create_badstatic ok"
   | Error e -> line ("C5.create_badstatic err:" ^ noise_fail e));
  let bad_eph = { i_eph with M.public_key = String.make 33 'a' } in
  (match create true i_static (Some bad_eph) with
   | Ok _ -> line "C5.create_badeph ok"
   | Error e -> line ("C5.create_badeph err:" ^ noise_fail e));
  (match create true i_static None with
   | Ok hs ->
       (match M.Noise.write hs "" with
        | Ok m -> line (Printf.sprintf "C5.create_noeph len=%d" (String.length m))
        | Error e -> line ("C5.create_noeph err:" ^ noise_fail e))
   | Error e -> line ("C5.create_noeph err:" ^ noise_fail e));
  (* split too early *)
  let hs_early =
    match create true i_static (Some i_eph) with Ok h -> h | Error _ -> assert false
  in
  (match M.Noise.split hs_early with
   | Ok _ -> line "C5.split_early ok"
   | Error e -> line ("C5.split_early err:" ^ noise_fail e));
  line ("C5.hash_after_fail " ^ oh (M.Noise.hash hs_early));
  line ("C5.remote_static_after_fail " ^ oh (M.Noise.remote_static hs_early));
  (* read truncated / oversize / bad msg2 *)
  let fresh_r () =
    match create false r_static (Some r_eph) with Ok h -> h | Error _ -> assert false
  in
  let fresh_i () =
    match create true i_static (Some i_eph) with Ok h -> h | Error _ -> assert false
  in
  line ("C5.read_trunc31 " ^ nres (M.Noise.read (fresh_r ()) (String.make 31 'a')));
  line ("C5.read_empty " ^ nres (M.Noise.read (fresh_r ()) ""));
  line ("C5.read_oversize " ^ nres (M.Noise.read (fresh_r ()) (String.make 65536 'a')));
  line ("C5.read_maxsize " ^ nres (M.Noise.read (fresh_r ()) (String.make 65535 'a')));
  let hs_i2 = fresh_i () in
  let m1 = match M.Noise.write hs_i2 "" with Ok m -> m | Error _ -> "" in
  let hs_r2 = fresh_r () in
  ignore (M.Noise.read hs_r2 m1);
  let m2 = match M.Noise.write hs_r2 "" with Ok m -> m | Error _ -> "" in
  let m2_bad =
    let b = Bytes.of_string m2 in
    Bytes.set b 40 (Char.chr (Char.code (Bytes.get b 40) lxor 1));
    Bytes.to_string b
  in
  line ("C5.read_badmsg2 " ^ nres (M.Noise.read (fresh_i ()) m2_bad));
  line ("C5.read_truncmsg2 " ^ nres (M.Noise.read (fresh_i ()) (String.sub m2 0 (String.length m2 - 1))));
  (* low-order ephemeral: msg1 with e = zeros *)
  let hs_r3 = fresh_r () in
  line ("C5.read_zero_e " ^ nres (M.Noise.read hs_r3 (String.make 32 '\000')));
  line ("C5.write_after_zero_e " ^ nres (M.Noise.write hs_r3 ""));
  (* payload size boundary on write step 0 *)
  line ("C5.write_max " ^ nres (M.Noise.write (fresh_i ()) (String.make 65503 'a')));
  line ("C5.write_toolong " ^ nres (M.Noise.write (fresh_i ()) (String.make 65504 'a')));
  (* empty payloads full run *)
  let hi = fresh_i () and hr = fresh_r () in
  let m1 = match M.Noise.write hi "" with Ok m -> m | Error _ -> "" in
  ignore (M.Noise.read hr m1);
  let m2 = match M.Noise.write hr "" with Ok m -> m | Error _ -> "" in
  ignore (M.Noise.read hi m2);
  let m3 = match M.Noise.write hi "" with Ok m -> m | Error _ -> "" in
  line ("C5.empty_run " ^ nres (M.Noise.read hr m3));
  line ("C5.empty_hash_eq " ^ b2s (M.Noise.hash hi = M.Noise.hash hr))

(* ================= D: carriers, ciphers, frames ================= *)

type qcarrier = {
  q_inbox : string Queue.t;
  q_mutex : Mutex.t;
  q_cond : Condition.t;
  q_sent : string list ref;
  q_closed : bool ref;
  mutable q_peer : qcarrier option;
  mutable q_describe : Json.t option;
}

let q_new () =
  {
    q_inbox = Queue.create ();
    q_mutex = Mutex.create ();
    q_cond = Condition.create ();
    q_sent = ref [];
    q_closed = ref false;
    q_peer = None;
    q_describe = None;
  }

let q_pair () =
  let a = q_new () and b = q_new () in
  a.q_peer <- Some b;
  b.q_peer <- Some a;
  (a, b)

let q_carrier q : M.carrier =
  {
    M.send =
      (fun msg ->
        q.q_sent := msg :: !(q.q_sent);
        match q.q_peer with
        | Some peer ->
            Mutex.lock peer.q_mutex;
            Queue.push msg peer.q_inbox;
            Condition.signal peer.q_cond;
            Mutex.unlock peer.q_mutex
        | None -> ());
    receive =
      (fun () ->
        Mutex.lock q.q_mutex;
        let rec wait () =
          if not (Queue.is_empty q.q_inbox) then Some (Queue.pop q.q_inbox)
          else if !(q.q_closed) then None
          else (
            Condition.wait q.q_cond q.q_mutex;
            wait ())
        in
        let result = wait () in
        Mutex.unlock q.q_mutex;
        result);
    describe =
      (match q.q_describe with Some j -> Some (fun () -> j) | None -> None);
  }

let q_close q =
  Mutex.lock q.q_mutex;
  q.q_closed := true;
  Condition.signal q.q_cond;
  Mutex.unlock q.q_mutex

let sent_hex q =
  String.concat "," (List.map hex (List.rev !(q.q_sent)))

let frame_pair ?(interval = M.rekey_interval) () =
  let snapshot =
    {
      M.Noise.send_key = pattern_bytes 32 61;
      send_nonce = 0L;
      receive_key = pattern_bytes 32 62;
      receive_nonce = 0L;
    }
  in
  let mirror =
    {
      M.Noise.send_key = snapshot.M.Noise.receive_key;
      send_nonce = 0L;
      receive_key = snapshot.M.Noise.send_key;
      receive_nonce = 0L;
    }
  in
  let ta = match M.Noise.restore_transport snapshot with Ok t -> t | Error _ -> assert false in
  let tb = match M.Noise.restore_transport mirror with Ok t -> t | Error _ -> assert false in
  (M.make_ciphers ~interval ta, M.make_ciphers ~interval tb)

let () =
  (* ciphers with hooks + rekey interval *)
  let ca, cb = frame_pair ~interval:2 () in
  let hook_log = ref [] in
  ca.M.on_encrypt <- Some (fun p -> hook_log := ("enc:" ^ p) :: !hook_log);
  cb.M.on_decrypt <- Some (fun p -> hook_log := ("dec:" ^ p) :: !hook_log);
  let messages = [ "one"; "two"; "three"; "four"; "five" ] in
  List.iteri
    (fun i msg ->
      match M.cipher_encrypt ca msg with
      | Error e -> line (Printf.sprintf "D1.enc %d err:%s" i (noise_fail e))
      | Ok ct ->
          line (Printf.sprintf "D1.enc %d %s" i (hex ct));
          line
            (Printf.sprintf "D1.dec %d %s" i
               (match M.cipher_decrypt cb ct with
                | Ok p -> "ok:" ^ p
                | Error e -> "err:" ^ noise_fail e)))
    messages;
  line
    (Printf.sprintf "D1.counts sent=%d received=%d" ca.M.sent cb.M.received);
  line ("D1.hooks " ^ String.concat "," (List.rev !hook_log));
  (* raising hook is swallowed *)
  let ca2, _ = frame_pair () in
  ca2.M.on_encrypt <- Some (fun _ -> raise M.Refused);
  line
    ("D1.hook_raise "
    ^ (match M.cipher_encrypt ca2 "x" with
       | Ok ct -> "ok:" ^ hex ct
       | Error e -> "err:" ^ noise_fail e));
  (* interval 0 and negative *)
  let ca0, _ = frame_pair ~interval:0 () in
  line
    ("D1.interval0 "
    ^ outcome (fun () ->
          match M.cipher_encrypt ca0 "x" with
          | Ok ct -> "ok:" ^ hex ct
          | Error e -> "err:" ^ noise_fail e));
  let can, cbn = frame_pair ~interval:(-2) () in
  let ok_count = ref 0 in
  for _ = 1 to 4 do
    match M.cipher_encrypt can "m" with
    | Ok ct -> (
        match M.cipher_decrypt cbn ct with Ok _ -> incr ok_count | Error _ -> ())
    | Error _ -> ()
  done;
  line (Printf.sprintf "D1.interval_neg ok=%d" !ok_count);
  (* cipher error propagation keeps counters *)
  let ce, _ = frame_pair () in
  line
    ("D1.dec_err "
    ^ (match M.cipher_decrypt ce (String.make 20 '\005') with
       | Ok p -> "ok:" ^ p
       | Error e -> "err:" ^ noise_fail e));
  line (Printf.sprintf "D1.dec_err_received %d" ce.M.received);
  (* frames roundtrip at piece boundaries *)
  let roundtrip name size =
    let ca, cb = frame_pair () in
    let qa, qb = q_pair () in
    let msg = pattern_bytes size 71 in
    let w = outcome (fun () -> M.write_frames (q_carrier qa) ca msg; "ok") in
    let r =
      outcome (fun () -> "ok:" ^ hex (M.read_frames (q_carrier qb) cb))
    in
    line (Printf.sprintf "D2.%s write=%s read=%s wire=%s" name w r (sent_hex qa))
  in
  roundtrip "empty" 0;
  roundtrip "one" 1;
  roundtrip "piece" M.piece_length;
  roundtrip "piece_plus" (M.piece_length + 1);
  roundtrip "two_pieces" (2 * M.piece_length);
  roundtrip "big" 200000;
  (* write too large *)
  let ca, _ = frame_pair () in
  let qa, _ = q_pair () in
  line
    ("D2.write_toolarge "
    ^ outcome (fun () ->
          M.write_frames (q_carrier qa) ca (String.make (M.max_message + 1) 'a');
          "ok"));
  line (Printf.sprintf "D2.write_toolarge_sent %d" (List.length !(qa.q_sent)));
  (* frame_continues *)
  line ("D2.continues_empty " ^ b2s (M.frame_continues ""));
  line ("D2.continues_0 " ^ b2s (M.frame_continues "\000"));
  line ("D2.continues_1 " ^ b2s (M.frame_continues "\001x"));
  line ("D2.continues_2 " ^ b2s (M.frame_continues "\002"));
  (* read errors: crafted frames *)
  let read_crafted name frames =
    let ca, cb = frame_pair () in
    let qa, qb = q_pair () in
    List.iter
      (fun frame ->
        match M.cipher_encrypt ca frame with
        | Ok ct -> (q_carrier qa).M.send ct
        | Error _ -> ())
      frames;
    (* a frame that fails to encrypt (tag1_over) is never sent;
       close so the read observes end-of-stream instead of
       blocking forever *)
    q_close qb;
    line
      ("D3." ^ name ^ " "
      ^ outcome (fun () -> "ok:" ^ hex (M.read_frames (q_carrier qb) cb)))
  in
  read_crafted "empty_frame" [ "" ];
  read_crafted "tag2" [ "\002x" ];
  read_crafted "tag1_short" [ "\001x" ];
  read_crafted "tag1_exact" [ "\001" ^ String.make M.piece_length 'p'; "\000end" ];
  read_crafted "tag1_over" [ "\001" ^ String.make (M.piece_length + 1) 'p' ];
  read_crafted "tag0_only" [ "\000" ];
  (* read closed *)
  let _, cb = frame_pair () in
  let _, qb = q_pair () in
  q_close qb;
  line
    ("D3.closed "
    ^ outcome (fun () -> "ok:" ^ hex (M.read_frames (q_carrier qb) cb)));
  (* read decrypt error *)
  let _, cb2 = frame_pair () in
  let qa3, qb3 = q_pair () in
  (q_carrier qa3).M.send (String.make 30 '\009');
  line
    ("D3.badct "
    ^ outcome (fun () -> "ok:" ^ hex (M.read_frames (q_carrier qb3) cb2)));
  (* write send failure propagates *)
  let ca4, _ = frame_pair () in
  let failing : M.carrier =
    {
      M.send = (fun _ -> raise M.Closed);
      receive = (fun () -> None);
      describe = None;
    }
  in
  line
    ("D3.write_send_fail "
    ^ outcome (fun () -> M.write_frames failing ca4 "hello"; "ok"));
  (* write cipher failure -> Refused *)
  let ce2, _ = frame_pair () in
  ignore (M.cipher_decrypt ce2 (String.make 20 '\001'));
  let qa5, _ = q_pair () in
  line
    ("D3.write_cipher_fail "
    ^ outcome (fun () -> M.write_frames (q_carrier qa5) ce2 "hello"; "ok"));
  (* receive_exact *)
  let qa6, qb6 = q_pair () in
  (q_carrier qa6).M.send "abc";
  line ("D4.exact_ok " ^ outcome (fun () -> hex (M.receive_exact (q_carrier qb6) 3)));
  (q_carrier qa6).M.send "abcd";
  line ("D4.exact_long " ^ outcome (fun () -> hex (M.receive_exact (q_carrier qb6) 3)));
  q_close qb6;
  line ("D4.exact_none " ^ outcome (fun () -> hex (M.receive_exact (q_carrier qb6) 3)))

(* ================= E: handshakes ================= *)

let identity seed =
  match M.identity_of_seed (pattern_bytes 32 seed) with
  | Some id -> id
  | None -> assert false

let home_identity = identity 81
let worker_identity = identity 82
let other_identity = identity 83

let run_handshake ?(secret = None) ?(home = home_identity.M.public_key)
    ?(auth = fun ~key:_ ~has_secret:_ ~secret:_ -> Some "gpu") ?(interval = None)
    ?(dial_identity = worker_identity) () =
  let qa, qb = q_pair () in
  let auth_log = ref [] in
  let authenticate ~key ~has_secret ~secret =
    auth_log :=
      Printf.sprintf "key=%s has=%s secret=%s" (hex key) (b2s has_secret)
        (hex secret)
      :: !auth_log;
    auth ~key ~has_secret ~secret
  in
  let accept_result = ref "" in
  let accept_thread =
    Thread.create
      (fun () ->
        accept_result :=
          outcome (fun () ->
              let machine, key, _ciphers =
                M.accept_handshake (q_carrier qb) ~identity:home_identity
                  ~authenticate
                  ~static:(fixed_pair 53) ~ephemeral:(fixed_pair 54)
                  ?rekey_interval:interval ()
              in
              Printf.sprintf "ok machine=%s key=%s" machine (hex key));
        (* unblock a dial still waiting on the welcome *)
        q_close qa)
      ()
  in
  let dial_result =
    outcome (fun () ->
        let machine, _ciphers =
          M.dial_handshake (q_carrier qa) ~home ~identity:dial_identity ?secret
            ~static:(fixed_pair 51) ~ephemeral:(fixed_pair 52)
            ?rekey_interval:interval ()
        in
        "ok machine=" ^ machine)
  in
  (* unblock an accept still waiting on msg1/msg3 *)
  q_close qb;
  Thread.join accept_thread;
  (dial_result, !accept_result, List.rev !auth_log, sent_hex qa, sent_hex qb)

let () =
  let d, a, log, wa, wb = run_handshake () in
  line ("E1.dial " ^ d);
  line ("E1.accept " ^ a);
  line ("E1.auth " ^ String.concat ";" log);
  line ("E1.wire_dial " ^ wa);
  line ("E1.wire_accept " ^ wb);
  (* frame exchange after handshake *)
  let qa, qb = q_pair () in
  let accept_out = ref None in
  let t =
    Thread.create
      (fun () ->
        accept_out :=
          Some
            (M.accept_handshake (q_carrier qb) ~identity:home_identity
               ~authenticate:(fun ~key:_ ~has_secret:_ ~secret:_ -> Some "gpu")
               ~static:(fixed_pair 53) ~ephemeral:(fixed_pair 54) ()))
      ()
  in
  let _machine, dial_ciphers =
    M.dial_handshake (q_carrier qa) ~home:home_identity.M.public_key
      ~identity:worker_identity ~static:(fixed_pair 51)
      ~ephemeral:(fixed_pair 52) ()
  in
  Thread.join t;
  (match !accept_out with
   | Some (_, _, accept_ciphers) ->
       M.write_frames (q_carrier qa) dial_ciphers "after-handshake";
       line
         ("E1.frames "
         ^ outcome (fun () -> M.read_frames (q_carrier qb) accept_ciphers));
       M.write_frames (q_carrier qb) accept_ciphers "reply-frames";
       line
         ("E1.frames_back "
         ^ outcome (fun () -> M.read_frames (q_carrier qa) dial_ciphers))
   | None -> line "E1.frames missing");
  let secret = pattern_bytes 32 84 in
  let d, a, log, _, _ = run_handshake ~secret:(Some secret) () in
  line ("E2.dial " ^ d);
  line ("E2.accept " ^ a);
  line ("E2.auth " ^ String.concat ";" log);
  let d, a, log, _, _ =
    run_handshake ~auth:(fun ~key:_ ~has_secret:_ ~secret:_ -> None) ()
  in
  line ("E3.dial " ^ d);
  line ("E3.accept " ^ a);
  line ("E3.auth " ^ String.concat ";" log);
  (* wrong home: dial refuses; unblock accept with 193 zeros *)
  let qa, qb = q_pair () in
  let accept_result = ref "" in
  let t =
    Thread.create
      (fun () ->
        accept_result :=
          outcome (fun () ->
              let machine, _, _ =
                M.accept_handshake (q_carrier qb) ~identity:home_identity
                  ~authenticate:(fun ~key:_ ~has_secret:_ ~secret:_ -> Some "gpu")
                  ~static:(fixed_pair 53) ~ephemeral:(fixed_pair 54) ()
              in
              "ok " ^ machine))
      ()
  in
  let d =
    outcome (fun () ->
        let machine, _ =
          M.dial_handshake (q_carrier qa) ~home:other_identity.M.public_key
            ~identity:worker_identity ~static:(fixed_pair 51)
            ~ephemeral:(fixed_pair 52) ()
        in
        "ok " ^ machine)
  in
  (q_carrier qa).M.send (String.make 193 '\000');
  Thread.join t;
  line ("E4.dial " ^ d);
  line ("E4.accept " ^ !accept_result);
  (* bad home length / bad secret length refuse before sending *)
  let d, a, _, wa, _ = run_handshake ~home:(String.make 31 'a') () in
  line ("E5.dial_badhome " ^ d);
  line ("E5.accept_badhome " ^ a);
  line ("E5.wire_badhome " ^ wa);
  let d, a, _, wa, _ = run_handshake ~secret:(Some (String.make 31 'a')) () in
  line ("E5.dial_badsecret " ^ d);
  line ("E5.accept_badsecret " ^ a);
  line ("E5.wire_badsecret " ^ wa);
  (* welcome name slug through authenticate *)
  let d, a, _, _, _ =
    run_handshake ~auth:(fun ~key:_ ~has_secret:_ ~secret:_ -> Some "BAD NAME!") ()
  in
  line ("E6.dial " ^ d);
  line ("E6.accept " ^ a);
  let d, a, _, _, _ = run_handshake ~auth:(fun ~key:_ ~has_secret:_ ~secret:_ -> Some "") () in
  line ("E6.dial_empty " ^ d);
  line ("E6.accept_empty " ^ a);
  (* rekey interval 1 handshake + frames *)
  let qa, qb = q_pair () in
  let accept_out = ref None in
  let t =
    Thread.create
      (fun () ->
        accept_out :=
          Some
            (M.accept_handshake (q_carrier qb) ~identity:home_identity
               ~authenticate:(fun ~key:_ ~has_secret:_ ~secret:_ -> Some "gpu")
               ~static:(fixed_pair 53) ~ephemeral:(fixed_pair 54)
               ~rekey_interval:1 ()))
      ()
  in
  let _m, dc =
    M.dial_handshake (q_carrier qa) ~home:home_identity.M.public_key
      ~identity:worker_identity ~static:(fixed_pair 51)
      ~ephemeral:(fixed_pair 52) ~rekey_interval:1 ()
  in
  Thread.join t;
  (match !accept_out with
   | Some (_, _, ac) ->
       M.write_frames (q_carrier qa) dc "r1";
       M.write_frames (q_carrier qa) dc "r2";
       line ("E7.frames1 " ^ outcome (fun () -> M.read_frames (q_carrier qb) ac));
       line ("E7.frames2 " ^ outcome (fun () -> M.read_frames (q_carrier qb) ac))
   | None -> line "E7.frames missing");
  (* manual dial: flag=2, flag0+nonzero secret, bad signature,
     short msg1, short msg3 *)
  let manual_dial name build_payload =
    let qa, qb = q_pair () in
    let accept_result = ref "" in
    let t =
      Thread.create
        (fun () ->
          accept_result :=
            outcome (fun () ->
                let machine, _, _ =
                  M.accept_handshake (q_carrier qb) ~identity:home_identity
                    ~authenticate:(fun ~key:_ ~has_secret:_ ~secret:_ -> Some "gpu")
                    ~static:(fixed_pair 53) ~ephemeral:(fixed_pair 54) ()
                in
                "ok " ^ machine))
        ()
      in
    let hs =
      match
        M.Noise.handshake_create ~initiator:true ~prologue:M.prologue
          ~static:(fixed_pair 51) ~ephemeral:(fixed_pair 52) ()
      with
      | Ok h -> h
      | Error _ -> assert false
    in
    let msg1 = match M.Noise.write hs "" with Ok m -> m | Error _ -> "" in
    (q_carrier qa).M.send msg1;
    let h1 = match M.Noise.hash hs with Some h -> h | None -> "" in
    let msg2 = match (q_carrier qa).M.receive () with Some m -> m | None -> "" in
    ignore h1;
    (match M.Noise.read hs msg2 with Ok _ -> () | Error _ -> ());
    let hash = match M.Noise.hash hs with Some h -> h | None -> "" in
    let payload = build_payload hash in
    (match payload with
     | Some p -> (
         match M.Noise.write hs p with
         | Ok m -> (q_carrier qa).M.send m
         | Error _ -> ())
     | None -> (q_carrier qa).M.send (String.make 192 '\000'));
    Thread.join t;
    line ("E8." ^ name ^ " " ^ !accept_result)
  in
  let sign_with identity hash =
    match
      M.identity_sign identity
        (M.machine_label ^ (fixed_pair 51).M.public_key ^ hash)
    with
    | Some s -> s
    | None -> ""
  in
  manual_dial "flag2" (fun hash ->
      Some
        (worker_identity.M.public_key ^ sign_with worker_identity hash ^ "\002"
       ^ String.make 32 '\000'));
  manual_dial "flag0_secret" (fun hash ->
      Some
        (worker_identity.M.public_key ^ sign_with worker_identity hash ^ "\000"
       ^ pattern_bytes 32 85));
  manual_dial "badsig" (fun hash ->
      Some
        (worker_identity.M.public_key ^ sign_with other_identity hash ^ "\000"
       ^ String.make 32 '\000'));
  manual_dial "short_payload" (fun _ -> Some "short");
  manual_dial "short_msg3" (fun _ -> None);
  (* short msg1 *)
  let qa, qb = q_pair () in
  let accept_result = ref "" in
  let t =
    Thread.create
      (fun () ->
        accept_result :=
          outcome (fun () ->
              let machine, _, _ =
                M.accept_handshake (q_carrier qb) ~identity:home_identity
                  ~authenticate:(fun ~key:_ ~has_secret:_ ~secret:_ -> Some "gpu")
                  ~static:(fixed_pair 53) ~ephemeral:(fixed_pair 54) ()
              in
              "ok " ^ machine))
      ()
  in
  (q_carrier qa).M.send (String.make 31 'a');
  Thread.join t;
  line ("E8.short_msg1 " ^ !accept_result);
  (* garbage msg1 of right length (zero ephemeral) *)
  let qa, qb = q_pair () in
  let accept_result = ref "" in
  let t =
    Thread.create
      (fun () ->
        accept_result :=
          outcome (fun () ->
              let machine, _, _ =
                M.accept_handshake (q_carrier qb) ~identity:home_identity
                  ~authenticate:(fun ~key:_ ~has_secret:_ ~secret:_ -> Some "gpu")
                  ~static:(fixed_pair 53) ~ephemeral:(fixed_pair 54) ()
              in
              "ok " ^ machine))
      ()
  in
  (q_carrier qa).M.send (String.make 32 '\000');
  Thread.join t;
  line ("E8.zero_msg1 " ^ !accept_result)

(* ================= F: names, hello, uuid, int_field ================= *)

let () =
  let names =
    [
      "gpu"; "g"; ""; "local"; "local1"; "GPU"; "1gpu"; "-gpu"; "gpu-";
      "gpu-box-1"; "gpu_box"; "gpu box"; String.make 63 'a'; String.make 64 'a';
      "a0"; "z9-"; "gpu."; "g\195\169pu";
    ]
  in
  List.iteri
    (fun i name ->
      line
        (Printf.sprintf "F1.valid %d %s welcome=%s" i (b2s (M.valid_machine_name name))
           (esc (M.welcome_name name))))
    names;
  let welcomes =
    [
      "BAD NAME!"; ""; "!!!"; "123"; "-x"; "Local"; "local"; String.make 100 'A';
      "a b c"; "\195\169\195\169"; "ok-name"; "9lives"; "x";
    ]
  in
  List.iteri
    (fun i name -> line (Printf.sprintf "F1.welcome %d %s" i (esc (M.welcome_name name))))
    welcomes;
  (* uuid shape *)
  let u = M.uuid () in
  let shape =
    String.length u = 36 && u.[8] = '-' && u.[13] = '-' && u.[18] = '-'
    && u.[23] = '-' && u.[14] = '4'
    && (u.[19] = '8' || u.[19] = '9' || u.[19] = 'a' || u.[19] = 'b')
  in
  line (Printf.sprintf "F2.uuid %s shape=%s" (cuuid u) (b2s shape));
  line (Printf.sprintf "F2.uuid2 %s" (cuuid (M.uuid ())));
  (* hello_json *)
  let hj shell version caps =
    Json.to_string
      (M.hello_json ~protocol:4 ~os:"linux" ~arch:"x64" ~home:"/home/u" ?shell
         ~instance:"inst-1" ?version ~capabilities:caps ())
  in
  line ("F3.hello_full " ^ esc (hj (Some "/bin/sh") (Some "0.2.0") [ "mux"; "bulk" ]));
  line ("F3.hello_min " ^ esc (hj None None []));
  line ("F3.hello_caps " ^ esc (hj None None [ "mux" ]));
  (* parse_hello *)
  let show_hello name bytes =
    match M.parse_hello bytes with
    | Ok h ->
        line
          (Printf.sprintf
             "F4.%s ok protocol=%d os=%s arch=%s home=%s shell=%s instance=%s version=%s caps=%s"
             name h.M.protocol h.M.os h.M.arch h.M.home
             (match h.M.shell with Some s -> s | None -> "-")
             h.M.instance
             (match h.M.version with Some s -> s | None -> "-")
             (String.concat "," h.M.capabilities))
    | Error (M.Protocol_mismatch { worker; server }) ->
        line (Printf.sprintf "F4.%s mismatch worker=%d server=%d" name worker server)
    | Error M.Protocol_error -> line ("F4." ^ name ^ " error")
  in
  let hello_obj fields = Json.to_string (Json.Object fields) in
  let base =
    [
      ("type", Json.String "hello");
      ("protocol", Json.Number "4");
      ("os", Json.String "linux");
      ("arch", Json.String "x64");
      ("home", Json.String "/home/u");
      ("instance", Json.String "inst-1");
      ("processes", Json.Array []);
    ]
  in
  show_hello "base" (hello_obj base);
  show_hello "p3"
    (hello_obj (List.map (fun (k, v) -> if k = "protocol" then (k, Json.Number "3") else (k, v)) base));
  show_hello "p2"
    (hello_obj (List.map (fun (k, v) -> if k = "protocol" then (k, Json.Number "2") else (k, v)) base));
  show_hello "p5"
    (hello_obj (List.map (fun (k, v) -> if k = "protocol" then (k, Json.Number "5") else (k, v)) base));
  show_hello "pstr"
    (hello_obj (List.map (fun (k, v) -> if k = "protocol" then (k, Json.String "3") else (k, v)) base));
  show_hello "pfrac"
    (hello_obj (List.map (fun (k, v) -> if k = "protocol" then (k, Json.Number "3.5") else (k, v)) base));
  show_hello "pe1"
    (hello_obj (List.map (fun (k, v) -> if k = "protocol" then (k, Json.Number "1e1") else (k, v)) base));
  show_hello "pneg"
    (hello_obj (List.map (fun (k, v) -> if k = "protocol" then (k, Json.Number "-1") else (k, v)) base));
  show_hello "badtype"
    (hello_obj (List.map (fun (k, v) -> if k = "type" then (k, Json.String "bye") else (k, v)) base));
  show_hello "notype" (hello_obj (List.filter (fun (k, _) -> k <> "type") base));
  show_hello "noos" (hello_obj (List.filter (fun (k, _) -> k <> "os") base));
  show_hello "noprocesses"
    (hello_obj (List.filter (fun (k, _) -> k <> "processes") base));
  show_hello "procobj"
    (hello_obj (List.map (fun (k, v) -> if k = "processes" then (k, Json.Object []) else (k, v)) base));
  show_hello "full"
    (hello_obj
       (base
       @ [
           ("shell", Json.String "/bin/bash");
           ("version", Json.String "0.2.0");
           ("capabilities", Json.Array [ Json.String "mux"; Json.Number "3"; Json.String "bulk"; Json.Null ]);
         ]));
  show_hello "caps_notarray"
    (hello_obj (base @ [ ("capabilities", Json.String "mux") ]));
  show_hello "shell_num"
    (hello_obj (base @ [ ("shell", Json.Number "3") ]));
  show_hello "badjson" "{oops";
  show_hello "array" "[]";
  show_hello "empty" "";
  show_hello "home_rel"
    (hello_obj (List.map (fun (k, v) -> if k = "home" then (k, Json.String "home/u") else (k, v)) base));
  show_hello "home_win"
    (hello_obj (List.map (fun (k, v) -> if k = "home" then (k, Json.String "C:\\Users\\u") else (k, v)) base));
  show_hello "home_unc"
    (hello_obj (List.map (fun (k, v) -> if k = "home" then (k, Json.String "\\\\server\\share") else (k, v)) base));
  (* valid_hello_home table *)
  let homes =
    [
      "/"; "/home/u"; ""; "C:\\"; "C:/"; "c:\\x"; "C:"; "1:\\"; "\\\\srv"; "\\x";
      "Z:/"; "ab:\\"; "C:x\\"; "C\\"; "//double";
    ]
  in
  List.iteri
    (fun i h -> line (Printf.sprintf "F5.home %d %s" i (b2s (M.valid_hello_home h))))
    homes;
  (* refusals *)
  line
    ("F6.refusal_mismatch "
    ^ jshow (M.refusal_json (M.Protocol_mismatch { worker = 2; server = 4 })));
  line ("F6.refusal_error " ^ jshow (M.refusal_json M.Protocol_error));
  line
    ("F6.describe_low "
    ^ esc (M.describe_refusal (M.Protocol_mismatch { worker = 2; server = 4 })));
  line
    ("F6.describe_high "
    ^ esc (M.describe_refusal (M.Protocol_mismatch { worker = 5; server = 4 })));
  line ("F6.describe_eq " ^ esc (M.describe_refusal (M.Protocol_mismatch { worker = 4; server = 4 })));
  line ("F6.describe_error " ^ esc (M.describe_refusal M.Protocol_error));
  (* int_field *)
  let int_cases =
    [
      ("n", Json.Number "42");
      ("neg", Json.Number "-7");
      ("frac", Json.Number "2.5");
      ("e3", Json.Number "1e3");
      ("neg0", Json.Number "-0");
      ("big", Json.Number "9007199254740991");
      ("toobig", Json.Number "9007199254740992");
      ("str", Json.String "42");
      ("bool", Json.Bool true);
      ("null", Json.Null);
      ("arr", Json.Array []);
    ]
  in
  List.iter
    (fun (name, value) ->
      let obj = Json.Object [ ("x", value) ] in
      line
        (Printf.sprintf "F7.int %s %s" name
           (match M.int_field obj "x" with
            | Some n -> string_of_int n
            | None -> "-")))
    int_cases;
  line
    ("F7.int_missing "
    ^ (match M.int_field (Json.Object []) "x" with
       | Some n -> string_of_int n
       | None -> "-"))
