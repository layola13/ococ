(* Differential oracle for the blob_store crate. Drives the real
   lib/blob_store.ml (copied verbatim by the runner) and real
   lib/json.ml against a real directory tree under
   /tmp/bs_blob_root. Unported dependencies are stub faces:
   message_stub.ml (scripted Identifier.descending),
   provider_bedrock_stub.ml (verbatim sha256_hex), mime_stub.ml
   (verbatim detect_media_type closure), sqlite_store_stub.ml
   (in-memory blob_v2/blob_ref_v2 SQL interpreter with scripted
   clock and failure knobs). The SLA harness mirrors the same
   state into BsHost (virtual FS, DB rows/refs, id script, clock,
   failure knobs) scenario for scenario. *)

let root = "/tmp/bs_blob_root"

let esc s =
  let buf = Buffer.create (String.length s + 8) in
  String.iter
    (fun c ->
      let code = Char.code c in
      if c = '"' then Buffer.add_string buf "\\\""
      else if c = '\\' then Buffer.add_string buf "\\\\"
      else if c = '\n' then Buffer.add_string buf "\\n"
      else if c = '\r' then Buffer.add_string buf "\\r"
      else if c = '\t' then Buffer.add_string buf "\\t"
      else if code >= 32 && code <= 126 then Buffer.add_char buf c
      else Buffer.add_string buf (Printf.sprintf "\\x%02x" code))
    s;
  Buffer.contents buf

let out name value = Printf.printf "%s [%s]\n" name (esc value)
let out_raw name value = Printf.printf "%s %s\n" name value
let out_int name v = Printf.printf "%s %d\n" name v
let out_bool name v =
  Printf.printf "%s %s\n" name (if v then "true" else "false")

let out_opt name = function
  | Some s -> out name ("some:" ^ s)
  | None -> out name "none"

let hex_digit c =
  match c with
  | '0' .. '9' -> Char.code c - Char.code '0'
  | 'a' .. 'f' -> Char.code c - Char.code 'a' + 10
  | 'A' .. 'F' -> Char.code c - Char.code 'A' + 10
  | _ -> 0

let unhex hex =
  String.init (String.length hex / 2) (fun i ->
      Char.chr ((hex_digit hex.[2 * i] * 16) + hex_digit hex.[(2 * i) + 1]))

let dump_error = function
  | Blob_store.Not_found id -> "not_found(" ^ esc id ^ ")"
  | Blob_store.In_use id -> "in_use(" ^ esc id ^ ")"
  | Blob_store.Invalid_cursor -> "invalid_cursor"
  | Blob_store.Unavailable message -> "unavailable(" ^ esc message ^ ")"

let out_info_result name = function
  | Ok info -> out_raw name ("ok:" ^ esc (Json.to_string info))
  | Error error -> out_raw name ("error:" ^ dump_error error)

let out_str_result name = function
  | Ok value -> out name ("ok:" ^ value)
  | Error error -> out_raw name ("error:" ^ dump_error error)

let out_unit_result name = function
  | Ok () -> out_raw name "ok"
  | Error error -> out_raw name ("error:" ^ dump_error error)

let out_list_result name = function
  | Ok (infos, previous, next) ->
      out_raw name
        (Printf.sprintf "ok:[%s] prev=%s next=%s"
           (String.concat ";"
              (List.map (fun info -> esc (Json.to_string info)) infos))
           (match previous with Some c -> esc c | None -> "-")
           (match next with Some c -> esc c | None -> "-"))
  | Error error -> out_raw name ("error:" ^ dump_error error)

let dump_row (row : Blob_store.row) =
  let opt = function Some s -> esc s | None -> "-" in
  Printf.sprintf
    "row(id=%s,session=%s,hash=%s,mime=%s,bytes=%s,name=%s,width=%s,\
     height=%s,duration=%s,metadata=%s,created=%s,updated=%s)"
    (esc row.id) (opt row.session_id) (esc row.hash) (esc row.mime)
    (esc row.bytes) (opt row.name) (opt row.width) (opt row.height)
    (opt row.duration_ms) (opt row.metadata) (esc row.created)
    (esc row.updated)

let out_row_opt name = function
  | Some row -> out_raw name ("some:" ^ dump_row row)
  | None -> out_raw name "none"

let out_anchor_result name = function
  | Ok (anchor : Blob_store.anchor) ->
      out_raw name
        (Printf.sprintf "ok:anchor(session=%s,mime=%s,time=%s,id=%s,prev=%s)"
           (match anchor.session_id with Some s -> esc s | None -> "-")
           (match anchor.mime with Some s -> esc s | None -> "-")
           (esc anchor.time) (esc anchor.id)
           (if anchor.previous then "true" else "false"))
  | Error error -> out_raw name ("error:" ^ dump_error error)

let out_content_result name f =
  match (try `Ok (f ()) with _ -> `Raised) with
  | `Raised -> out_raw name "raised"
  | `Ok (Ok (row, bytes)) ->
      out_raw name ("ok:" ^ dump_row row ^ " bytes=[" ^ esc bytes ^ "]")
  | `Ok (Error error) -> out_raw name ("error:" ^ dump_error error)

(* --- filesystem / db setup helpers --- *)

let rec rm_rf path =
  match (try Some (Unix.lstat path) with _ -> None) with
  | None -> ()
  | Some st ->
      if st.Unix.st_kind = Unix.S_DIR then begin
        (try Unix.chmod path 0o700 with _ -> ());
        Array.iter
          (fun name -> rm_rf (Filename.concat path name))
          (Sys.readdir path);
        Unix.rmdir path
      end
      else begin
        (try Unix.chmod path 0o600 with _ -> ());
        Sys.remove path
      end

let db = ref (Sqlite_store.create ())

let reset () =
  (* Pin the umask so seeded 0o755 directories dump as 755 on
     any host (the harness models the mode literally). *)
  ignore (Unix.umask 0o022);
  rm_rf root;
  Unix.mkdir root 0o755;
  Unix.chdir root;
  db := Sqlite_store.create ();
  Sqlite_store.set_now 0L;
  Message.Identifier.set_script []

let rec mkparents path =
  let parent = Filename.dirname path in
  if parent <> "." && parent <> "/" && not (Sys.file_exists parent) then begin
    mkparents parent;
    Unix.mkdir parent 0o755
  end

let seed_dir path mode =
  mkparents path;
  if not (Sys.file_exists path) then Unix.mkdir path mode;
  Unix.chmod path mode

let seed_file path content mode =
  mkparents path;
  let oc = open_out_bin path in
  output_string oc content;
  close_out oc;
  Unix.chmod path mode

let dump_fs name =
  let entries = ref [] in
  let rec walk dir =
    Array.iter
      (fun entry ->
        let path = if dir = "." then entry else dir ^ "/" ^ entry in
        let st = Unix.lstat path in
        if st.Unix.st_kind = Unix.S_DIR then begin
          entries :=
            (path, "dir", st.Unix.st_perm land 0o777, "") :: !entries;
          walk path
        end
        else begin
          let ic = open_in_bin path in
          let content = really_input_string ic (in_channel_length ic) in
          close_in ic;
          entries :=
            (path, "file", st.Unix.st_perm land 0o777, content) :: !entries
        end)
      (Sys.readdir dir)
  in
  walk ".";
  let entries =
    List.sort (fun (a, _, _, _) (b, _, _, _) -> String.compare a b) !entries
  in
  out_int (name ^ ".count") (List.length entries);
  List.iteri
    (fun i (path, kind, mode, content) ->
      out_raw
        (Printf.sprintf "%s[%d]" name i)
        (Printf.sprintf "%s|%s|%03o|[%s]" (esc path) kind mode (esc content)))
    entries

let dump_db name =
  let rows = Sqlite_store.dump_rows !db in
  out_int (name ^ ".rows") (List.length rows);
  List.iteri
    (fun i fields ->
      out_raw
        (Printf.sprintf "%s.row[%d]" name i)
        (String.concat "|"
           (List.map (function Some s -> esc s | None -> "-") fields)))
    rows;
  out_raw (name ^ ".refs")
    ("[" ^ String.concat ";" (List.map esc (Sqlite_store.dump_refs !db)) ^ "]")

let dump_log name =
  let entries = Sqlite_store.take_log !db in
  out_int (name ^ ".log") (List.length entries);
  List.iteri
    (fun i entry -> out (Printf.sprintf "%s.log[%d]" name i) entry)
    entries

let dump_state name =
  dump_fs (name ^ ".fs");
  dump_db (name ^ ".db");
  dump_log name

(* Deterministic valid blob ids / identifier suffixes. *)
let suffix_of n = Printf.sprintf "%012x%014d" n n
let id_of n = "blob_" ^ suffix_of n
let script_ids ns = Message.Identifier.set_script (List.map suffix_of ns)
let hash_of bytes = Provider_bedrock.sha256_hex bytes

let seed_row ?session_id ?name ?width ?height ?duration_ms ?metadata
    ~id ~hash ~mime ~bytes ~created ~updated () =
  Sqlite_store.seed_row !db
    [
      Some id;
      session_id;
      Some hash;
      Some mime;
      Some bytes;
      name;
      width;
      height;
      duration_ms;
      metadata;
      Some created;
      Some updated;
    ]

(* --- pure surface --- *)

let pure () =
  reset ();
  out "err.not_found" (Blob_store.error_message (Blob_store.Not_found "blob_x"));
  out "err.in_use" (Blob_store.error_message (Blob_store.In_use "blob_x"));
  out "err.invalid" (Blob_store.error_message Blob_store.Invalid_cursor);
  out "err.unavailable"
    (Blob_store.error_message (Blob_store.Unavailable "boom"));
  out "err.unavailable_empty"
    (Blob_store.error_message (Blob_store.Unavailable ""));
  let hash64 = String.make 64 'a' in
  List.iteri
    (fun i value -> out_bool (Printf.sprintf "is_hash[%d]" i) (Blob_store.is_hash value))
    [
      hash64;
      String.make 63 'a';
      String.make 65 'a';
      "";
      String.make 64 'A';
      String.make 64 'g';
      String.make 63 '0' ^ "f";
      String.make 63 '0' ^ "F";
      "0123456789abcdef" ^ "0123456789abcdef" ^ "0123456789abcdef"
      ^ "0123456789abcdef";
      String.make 32 'a' ^ " " ^ String.make 31 'a';
    ];
  List.iteri
    (fun i value -> out_bool (Printf.sprintf "is_id[%d]" i) (Blob_store.is_id value))
    [
      id_of 1;
      id_of 0;
      "blob_" ^ String.make 12 'f' ^ String.make 14 'Z';
      "blob_" ^ String.make 12 'g' ^ String.make 14 'a';
      "blob_" ^ String.make 12 'a' ^ String.make 13 'a' ^ "-";
      "blob_" ^ String.make 12 'a' ^ String.make 13 'a' ^ "_";
      "blob" ^ String.make 12 'a' ^ String.make 14 'a';
      "blob_" ^ String.make 11 'a' ^ String.make 14 'a';
      "blob_" ^ String.make 12 'a' ^ String.make 15 'a';
      "blob_" ^ String.make 12 'A' ^ String.make 14 'a';
      "";
      "blob_";
    ];
  List.iteri
    (fun i mime ->
      out (Printf.sprintf "kind[%d]" i) (Blob_store.kind_of_mime mime))
    [
      "image/png"; "image/"; "image"; "IMAGE/png"; "video/mp4"; "video";
      "audio/mpeg"; "audio/"; "application/pdf"; ""; "text/plain";
      "imagex/png"; " video/mp4";
    ];
  out_raw "columns" ("[" ^ String.concat ";" Blob_store.columns ^ "]");
  List.iteri
    (fun i hex ->
      out (Printf.sprintf "b64enc[%d]" i)
        (Blob_store.base64url_encode (unhex hex)))
    [
      ""; "66"; "666f"; "666f6f"; "666f6f62"; "666f6f6261"; "666f6f626172";
      "00"; "ff"; "00ff"; "fbfffe"; "000000"; "ffffff"; "0102030405";
      "68656c6c6f20776f726c64";
    ];
  List.iteri
    (fun i value ->
      out_opt (Printf.sprintf "b64dec[%d]" i) (Blob_store.base64url_decode value))
    [
      ""; "Zg"; "Zm8"; "Zm9v"; "Zm9vYg"; "Zm9vYmE"; "Zm9vYmFy"; "AA"; "AAA";
      "AAAA"; "_w"; "-_--"; "Zg=="; "Z"; "Zm9vY"; "Zm9!"; "Zm 9v"; "AB";
      "AAB"; "____"; "----"; "Zm9v\n"; "éé";
    ];
  let anchor session_id mime time id previous : Blob_store.anchor =
    { session_id; mime; time; id; previous }
  in
  List.iteri
    (fun i value ->
      out (Printf.sprintf "cursor_of[%d]" i) (Blob_store.cursor_of_anchor value))
    [
      anchor None None "1000" (id_of 3) false;
      anchor (Some "ses_1") None "1000" (id_of 3) true;
      anchor None (Some "image/png") "0" (id_of 0) false;
      anchor (Some "s\"\\\n") (Some "a/b") "-5" (id_of 9) true;
      anchor (Some "") (Some "") "9999999999999" (id_of 10) false;
    ];
  let cursor_texts =
    [
      "{\"time\":1000,\"id\":\"" ^ id_of 3 ^ "\",\"direction\":\"next\"}";
      "{\"sessionID\":\"ses_1\",\"mime\":\"image/\",\"time\":5,\"id\":\""
      ^ id_of 4 ^ "\",\"direction\":\"previous\",\"extra\":[1,2]}";
      "{\"time\":0x10,\"id\":\"" ^ id_of 3 ^ "\",\"direction\":\"next\"}";
      "{\"time\":1_000,\"id\":\"" ^ id_of 3 ^ "\",\"direction\":\"next\"}";
      "{\"time\":+5,\"id\":\"" ^ id_of 3 ^ "\",\"direction\":\"next\"}";
      "{\"time\":-0,\"id\":\"" ^ id_of 3 ^ "\",\"direction\":\"next\"}";
      "{\"time\":1.5,\"id\":\"" ^ id_of 3 ^ "\",\"direction\":\"next\"}";
      "{\"time\":1e3,\"id\":\"" ^ id_of 3 ^ "\",\"direction\":\"next\"}";
      "{\"time\":\"1000\",\"id\":\"" ^ id_of 3 ^ "\",\"direction\":\"next\"}";
      "{\"id\":\"" ^ id_of 3 ^ "\",\"direction\":\"next\"}";
      "{\"time\":1000,\"direction\":\"next\"}";
      "{\"time\":1000,\"id\":\"" ^ id_of 3 ^ "\"}";
      "{\"time\":1000,\"id\":\"nope\",\"direction\":\"next\"}";
      "{\"time\":1000,\"id\":\"" ^ id_of 3 ^ "\",\"direction\":\"up\"}";
      "{\"time\":1000,\"id\":\"" ^ id_of 3 ^ "\",\"direction\":\"NEXT\"}";
      "{\"sessionID\":42,\"mime\":null,\"time\":7,\"id\":\"" ^ id_of 5
      ^ "\",\"direction\":\"next\"}";
      "{\"time\":4611686018427387903,\"id\":\"" ^ id_of 3
      ^ "\",\"direction\":\"next\"}";
      "{\"time\":4611686018427387904,\"id\":\"" ^ id_of 3
      ^ "\",\"direction\":\"next\"}";
      "{\"time\":1000,\"time\":2000,\"id\":\"" ^ id_of 3
      ^ "\",\"direction\":\"next\"}";
      "[1,2,3]";
      "\"hello\"";
      "null";
      "{not json}";
      "";
      "  { \"time\" : 42 , \"id\" : \"" ^ id_of 6
      ^ "\" , \"direction\" : \"previous\" , }  ";
      "// comment\n{\"time\":42,\"id\":\"" ^ id_of 6
      ^ "\",\"direction\":\"next\"}";
    ]
  in
  List.iteri
    (fun i text ->
      out_anchor_result
        (Printf.sprintf "anchor_of[%d]" i)
        (Blob_store.anchor_of_cursor (Blob_store.base64url_encode text)))
    cursor_texts;
  List.iteri
    (fun i cursor ->
      out_anchor_result
        (Printf.sprintf "anchor_bad[%d]" i)
        (Blob_store.anchor_of_cursor cursor))
    [ ""; "!"; "A"; "===="; "Zm9v"; "e30"; "W10" ];
  (* row_of shapes *)
  let full =
    [
      Some (id_of 1); Some "ses"; Some hash64; Some "image/png"; Some "12";
      Some "n"; Some "3"; Some "4"; Some "5"; Some "{}"; Some "100";
      Some "200";
    ]
  in
  out_row_opt "row_of.full" (Blob_store.row_of full);
  out_row_opt "row_of.empty" (Blob_store.row_of []);
  out_row_opt "row_of.short" (Blob_store.row_of (List.filteri (fun i _ -> i < 11) full));
  out_row_opt "row_of.long" (Blob_store.row_of (full @ [ Some "x" ]));
  List.iteri
    (fun i _ ->
      out_row_opt
        (Printf.sprintf "row_of.none[%d]" i)
        (Blob_store.row_of
           (List.mapi (fun j field -> if j = i then None else field) full)))
    full;
  (* info_of_row variants *)
  let mkrow ?session_id ?name ?width ?height ?duration_ms ?metadata ~mime
      () : Blob_store.row =
    {
      id = id_of 7;
      session_id;
      hash = hash64;
      mime;
      bytes = "12";
      name;
      width;
      height;
      duration_ms;
      metadata;
      created = "100";
      updated = "200";
    }
  in
  let infos =
    [
      mkrow ~mime:"image/png" ~width:"3" ~height:"4" ();
      mkrow ~mime:"image/png" ~width:"3" ();
      mkrow ~mime:"image/png" ~height:"4" ~duration_ms:"9" ();
      mkrow ~mime:"video/mp4" ~width:"3" ~height:"4" ~duration_ms:"9" ();
      mkrow ~mime:"video/mp4" ();
      mkrow ~mime:"audio/mpeg" ~width:"3" ~height:"4" ~duration_ms:"9" ();
      mkrow ~mime:"application/pdf" ~width:"3" ~height:"4" ~duration_ms:"9" ();
      mkrow ~mime:"text/plain" ~session_id:"ses_9" ~name:"a.txt" ();
      mkrow ~mime:"text/plain" ~metadata:"{\"k\":[1,true,null,\"x\"]}" ();
      mkrow ~mime:"text/plain" ~metadata:"{bad json" ();
      mkrow ~mime:"text/plain" ~metadata:"42" ();
      mkrow ~mime:"text/plain" ~metadata:"\"str\"" ();
      mkrow ~mime:"text/plain" ~metadata:"{\"a\":1,\"a\":2}" ();
      mkrow ~mime:"text/plain" ~metadata:"{\"a\":1,}" ();
      mkrow ~mime:"text/plain" ~metadata:"/*c*/{\"a\":\"\\u00e9\\ud83d\\ude00\"}" ();
      mkrow ~mime:"text/plain" ~session_id:"" ~name:"" ~metadata:"" ();
      { (mkrow ~mime:"image/png" ()) with bytes = "007"; created = "1e3" };
      mkrow ~mime:"image/png" ~name:"na\"me\\\n\x01\x1f\x7f\x80" ();
    ]
  in
  List.iteri
    (fun i row ->
      out (Printf.sprintf "info[%d]" i)
        (Json.to_string (Blob_store.info_of_row row)))
    infos;
  List.iteri
    (fun i (a, b) ->
      out (Printf.sprintf "concat[%d]" i) (Filename.concat a b))
    [
      ("", "h"); ("a", "h"); ("a/", "h"); ("/", "h"); ("a", "/h"); (".", "h");
      ("a//", "h"); ("", "/h"); ("a/b", "c/d");
    ];
  List.iteri
    (fun i a -> out (Printf.sprintf "dirname[%d]" i) (Filename.dirname a))
    [ "a"; "a/b"; "/a"; "/"; ""; "."; "a/"; "/a/b/"; "a//b"; ".."; "../x"; "a/b/c"; "//x" ];
  List.iteri
    (fun i (dir, hash) -> out (Printf.sprintf "path[%d]" i) (Blob_store.path dir hash))
    [ ("blobs", hash64); ("", hash64); ("blobs/", hash64) ];
  List.iteri
    (fun i value -> out (Printf.sprintf "sql_text[%d]" i) (Sqlite_store.sql_text value))
    [ ""; "abc"; "a'b"; "\x00\xff\n"; "é" ];
  out "sql_text_opt.none" (Sqlite_store.sql_text_opt None);
  out "sql_text_opt.some" (Sqlite_store.sql_text_opt (Some "x"));
  script_ids [ 11; 12 ];
  out "create_id[0]" (Blob_store.create_id ());
  out "create_id[1]" (Blob_store.create_id ())

(* --- stage --- *)

let stage_section () =
  reset ();
  script_ids [ 21; 22; 23; 24; 25; 26; 27; 28 ];
  out_str_result "stage.new" (Blob_store.stage "a/b/blobs" "hello blob");
  dump_state "stage.new";
  out_str_result "stage.again" (Blob_store.stage "a/b/blobs" "hello blob");
  out_str_result "stage.empty" (Blob_store.stage "a/b/blobs" "");
  out_str_result "stage.binary"
    (Blob_store.stage "a/b/blobs" (unhex "00ff10fe80"));
  dump_state "stage.more";
  (* existing file with other content: chmod only *)
  let hash = hash_of "seeded bytes" in
  seed_file ("blobs/" ^ hash) "old content" 0o644;
  out_str_result "stage.existing" (Blob_store.stage "blobs" "seeded bytes");
  dump_state "stage.existing";
  (* target is a directory *)
  let hash2 = hash_of "dir target" in
  seed_dir ("blobs/" ^ hash2) 0o755;
  out_str_result "stage.dir_target" (Blob_store.stage "blobs" "dir target");
  dump_state "stage.dir_target";
  (* dir is a file / under a file *)
  seed_file "afile" "x" 0o644;
  out_str_result "stage.dir_is_file" (Blob_store.stage "afile" "data1");
  out_str_result "stage.under_file" (Blob_store.stage "afile/sub" "data2");
  dump_state "stage.file_dir";
  (* part file pre-existing: write_part EEXIST, part unlinked *)
  script_ids [ 31 ];
  seed_dir "parts" 0o755;
  seed_file ("parts/" ^ id_of 31 ^ ".part") "pre-existing" 0o644;
  out_str_result "stage.part_exists" (Blob_store.stage "parts" "part data");
  dump_state "stage.part_exists";
  (* dir shapes *)
  script_ids [ 32; 33; 34 ];
  out_str_result "stage.dir_empty" (Blob_store.stage "" "root data");
  out_str_result "stage.dir_dot" (Blob_store.stage "." "dot data");
  out_str_result "stage.dir_slash" (Blob_store.stage "slash/" "slash data");
  dump_state "stage.dir_shapes";
  (* long bytes crossing sha block boundaries *)
  script_ids [ 35 ];
  let long = String.init 10000 (fun i -> Char.chr (i mod 251)) in
  out_str_result "stage.long" (Blob_store.stage "blobs" long);
  dump_state "stage.long"

(* --- write / get / content --- *)

let mime_cases =
  [
    "89504e470d0a1a0a0000000d49484452";
    "ffd8ffe000104a46494600";
    "47494638396101000100";
    "52494646240000005745425056503820";
    "524946462400000057415645666d7420";
    "5249464624000000415649204c495354";
    "524946462400000058585858";
    "464f524d0000001041494646";
    "464f524d0000001041494643";
    "464f524d0000001058585858";
    "255044462d312e37";
    "00000018667479706176696600000000";
    "00000018667479706d6966310000000061766966";
    "00000018667479706d69663100000000";
    "00000018667479706865696300000000";
    "00000018667479707174202000000000";
    "00000018667479704d34412000000000";
    "000000186674797069736f6d00000000";
    "1a45dfa393428288";
    "49443303000000000000";
    "49443305000000000000";
    "fff1508000000000";
    "fffb900000000000";
    "4f67675300807468656f7261";
    "4f6767530000000000000000000000000000000000000000000000000000";
    "664c614300000022";
    "89504e47";
    "ffd8";
    "";
    "00";
    "68656c6c6f";
  ]

let write_section () =
  reset ();
  Sqlite_store.set_now 1700000000000L;
  script_ids (List.init 40 (fun i -> 100 + i));
  List.iteri
    (fun i hex ->
      out_info_result
        (Printf.sprintf "write.mime[%d]" i)
        (Blob_store.write !db "blobs" (unhex hex)))
    mime_cases;
  dump_state "write.mime";
  reset ();
  Sqlite_store.set_now 1700000001000L;
  script_ids [ 201; 202; 203; 204; 205; 206; 207; 208 ];
  out_info_result "write.claimed"
    (Blob_store.write !db "blobs" ~mime:"text/plain" "plain text");
  out_info_result "write.detected_wins"
    (Blob_store.write !db "blobs" ~mime:"text/plain"
       (unhex "89504e470d0a1a0a"));
  out_info_result "write.session_name"
    (Blob_store.write !db "blobs" ~session_id:"ses_42" ~name:"note.txt"
       ~mime:"text/plain" "named");
  out_info_result "write.empty_session_name"
    (Blob_store.write !db "blobs" ~session_id:"" ~name:"" "");
  out_info_result "write.same_bytes"
    (Blob_store.write !db "blobs" ~session_id:"ses_43" "plain text");
  out_info_result "write.binary_name"
    (Blob_store.write !db "blobs" ~name:"na\x00me\xff" "bin");
  dump_state "write.basic";
  out_info_result "get.ok" (Blob_store.get !db (id_of 203));
  out_info_result "get.missing" (Blob_store.get !db (id_of 999));
  out_row_opt "find_row.ok" (Blob_store.find_row !db (id_of 201));
  out_row_opt "find_row.missing" (Blob_store.find_row !db "nope");
  Sqlite_store.set_fail_query !db "database is locked";
  out_info_result "get.query_fail" (Blob_store.get !db (id_of 201));
  dump_log "get.query_fail";
  (* malformed seeded row: NULL mime *)
  Sqlite_store.seed_row !db
    [
      Some (id_of 210); None; Some (String.make 64 'b'); None; Some "3";
      None; None; None; None; None; Some "5"; Some "6";
    ];
  out_info_result "get.malformed" (Blob_store.get !db (id_of 210));
  dump_log "get.malformed";
  (* content *)
  out_content_result "content.full" (fun () ->
      Blob_store.content !db "blobs" (id_of 203) ());
  out_content_result "content.range" (fun () ->
      Blob_store.content !db "blobs" (id_of 203) ~range:(1, 3) ());
  out_content_result "content.range_beyond" (fun () ->
      Blob_store.content !db "blobs" (id_of 203) ~range:(100, 5) ());
  out_content_result "content.range_overrun" (fun () ->
      Blob_store.content !db "blobs" (id_of 203) ~range:(3, 100) ());
  out_content_result "content.range_zero" (fun () ->
      Blob_store.content !db "blobs" (id_of 203) ~range:(0, 0) ());
  out_content_result "content.range_neg_offset" (fun () ->
      Blob_store.content !db "blobs" (id_of 203) ~range:(-1, 2) ());
  out_content_result "content.range_neg_length" (fun () ->
      Blob_store.content !db "blobs" (id_of 203) ~range:(0, -1) ());
  out_content_result "content.missing_row" (fun () ->
      Blob_store.content !db "blobs" (id_of 999) ());
  (* row whose file is missing / hash invalid / bytes non-numeric *)
  seed_row ~id:(id_of 211) ~hash:(String.make 64 'c') ~mime:"text/plain"
    ~bytes:"4" ~created:"7" ~updated:"8" ();
  out_content_result "content.missing_file" (fun () ->
      Blob_store.content !db "blobs" (id_of 211) ());
  seed_row ~id:(id_of 212) ~hash:"../escape" ~mime:"text/plain" ~bytes:"4"
    ~created:"7" ~updated:"8" ();
  seed_file "escape" "escaped" 0o644;
  out_content_result "content.bad_hash" (fun () ->
      Blob_store.content !db "blobs" (id_of 212) ());
  let hash213 = hash_of "thirteen" in
  seed_row ~id:(id_of 213) ~hash:hash213 ~mime:"text/plain" ~bytes:"abc"
    ~created:"7" ~updated:"8" ();
  seed_file ("blobs/" ^ hash213) "thirteen" 0o400;
  out_content_result "content.bad_bytes" (fun () ->
      Blob_store.content !db "blobs" (id_of 213) ());
  out_content_result "content.bad_bytes_range" (fun () ->
      Blob_store.content !db "blobs" (id_of 213) ~range:(0, 4) ());
  let hash214 = hash_of "fourteen" in
  seed_row ~id:(id_of 214) ~hash:hash214 ~mime:"text/plain" ~bytes:"-3"
    ~created:"7" ~updated:"8" ();
  seed_file ("blobs/" ^ hash214) "fourteen" 0o400;
  out_content_result "content.neg_bytes" (fun () ->
      Blob_store.content !db "blobs" (id_of 214) ());
  let hash215 = hash_of "fifteen" in
  seed_row ~id:(id_of 215) ~hash:hash215 ~mime:"text/plain" ~bytes:"7"
    ~created:"7" ~updated:"8" ();
  seed_dir ("blobs/" ^ hash215) 0o755;
  out_content_result "content.dir_file" (fun () ->
      Blob_store.content !db "blobs" (id_of 215) ());
  dump_state "content"

let write_fail_section () =
  reset ();
  Sqlite_store.set_now 1700000002000L;
  script_ids [ 301; 301; 302; 303; 304; 305; 306; 307 ];
  out_info_result "writefail.first"
    (Blob_store.write !db "blobs" "first bytes");
  out_info_result "writefail.dup_id"
    (Blob_store.write !db "blobs" "other bytes");
  dump_state "writefail.dup_id";
  Sqlite_store.set_fail_exec !db "disk I/O error";
  out_info_result "writefail.exec"
    (Blob_store.write !db "blobs" "exec fail bytes");
  dump_state "writefail.exec";
  Sqlite_store.set_fail_begin !db "database is locked";
  out_info_result "writefail.begin"
    (Blob_store.write !db "blobs" "begin fail bytes");
  dump_state "writefail.begin";
  Sqlite_store.set_fail_commit !db "commit failed";
  out_info_result "writefail.commit"
    (Blob_store.write !db "blobs" "commit fail bytes");
  dump_state "writefail.commit";
  (* part pre-existing *)
  seed_file ("blobs/" ^ id_of 306 ^ ".part") "pre" 0o644;
  out_info_result "writefail.part"
    (Blob_store.write !db "blobs" "part bytes");
  dump_state "writefail.part";
  (* dir is a file *)
  seed_file "afile" "x" 0o644;
  out_info_result "writefail.dir_file"
    (Blob_store.write !db "afile/sub" "dir bytes");
  dump_state "writefail.dir_file";
  (* clock edges: negative and beyond 63-bit int *)
  Sqlite_store.set_now (-5L);
  out_info_result "writefail.neg_now"
    (Blob_store.write !db "blobs" "neg now");
  script_ids [ 308 ];
  Sqlite_store.set_now 4611686018427387909L;
  out_info_result "writefail.big_now"
    (Blob_store.write !db "blobs" "big now");
  dump_state "writefail.clock"

(* --- list --- *)

let list_section () =
  reset ();
  let seed n session mime created =
    seed_row ?session_id:session ~id:(id_of n)
      ~hash:(Printf.sprintf "%064x" n) ~mime ~bytes:"1"
      ~created:(string_of_int created) ~updated:(string_of_int created) ()
  in
  seed 401 (Some "ses_a") "image/png" 100;
  seed 402 (Some "ses_a") "image/jpeg" 200;
  seed 403 (Some "ses_b") "image/png" 200;
  seed 404 None "video/mp4" 300;
  seed 405 (Some "ses_a") "text/plain" 200;
  seed 406 None "image/png" 50;
  seed 407 (Some "ses_b") "audio/mpeg" 400;
  seed 408 (Some "ses_a") "image/png" 200;
  out_list_result "list.default" (Blob_store.list !db ());
  out_list_result "list.limit3" (Blob_store.list !db ~limit:3 ());
  out_list_result "list.limit0" (Blob_store.list !db ~limit:0 ());
  out_list_result "list.limit_neg" (Blob_store.list !db ~limit:(-1) ());
  out_list_result "list.limit_big" (Blob_store.list !db ~limit:1000 ());
  out_list_result "list.session" (Blob_store.list !db ~session_id:"ses_a" ());
  out_list_result "list.session_none"
    (Blob_store.list !db ~session_id:"ses_zzz" ());
  out_list_result "list.mime_prefix" (Blob_store.list !db ~mime:"image/" ());
  out_list_result "list.mime_exact"
    (Blob_store.list !db ~mime:"image/png" ());
  out_list_result "list.mime_longer"
    (Blob_store.list !db ~mime:"image/pngx" ());
  out_list_result "list.mime_empty" (Blob_store.list !db ~mime:"" ());
  out_list_result "list.session_mime"
    (Blob_store.list !db ~session_id:"ses_a" ~mime:"image/" ());
  dump_log "list.filters";
  (* paging walk forward then backward *)
  let page1 = Blob_store.list !db ~limit:3 () in
  out_list_result "list.page1" page1;
  let cursor1 =
    match page1 with Ok (_, _, Some c) -> c | _ -> "missing"
  in
  let page2 = Blob_store.list !db ~limit:3 ~cursor:cursor1 () in
  out_list_result "list.page2" page2;
  let cursor2 =
    match page2 with Ok (_, _, Some c) -> c | _ -> "missing"
  in
  let page3 = Blob_store.list !db ~limit:3 ~cursor:cursor2 () in
  out_list_result "list.page3" page3;
  let cursor3 =
    match page3 with Ok (_, _, Some c) -> c | _ -> "missing"
  in
  out_list_result "list.page4" (Blob_store.list !db ~limit:3 ~cursor:cursor3 ());
  let prev2 =
    match page2 with Ok (_, Some c, _) -> c | _ -> "missing"
  in
  out_list_result "list.back1" (Blob_store.list !db ~limit:3 ~cursor:prev2 ());
  let prev3 =
    match page3 with Ok (_, Some c, _) -> c | _ -> "missing"
  in
  let back2 = Blob_store.list !db ~limit:3 ~cursor:prev3 () in
  out_list_result "list.back2" back2;
  let prev_back2 =
    match back2 with Ok (_, Some c, _) -> c | _ -> "missing"
  in
  out_list_result "list.back3"
    (Blob_store.list !db ~limit:3 ~cursor:prev_back2 ());
  dump_log "list.paging";
  (* cursor filter overrides passed filters *)
  let filtered = Blob_store.list !db ~session_id:"ses_a" ~limit:2 () in
  out_list_result "list.filtered1" filtered;
  let fcursor =
    match filtered with Ok (_, _, Some c) -> c | _ -> "missing"
  in
  out_list_result "list.filtered2_override"
    (Blob_store.list !db ~session_id:"ses_b" ~mime:"video/" ~limit:2
       ~cursor:fcursor ());
  out_list_result "list.bad_cursor"
    (Blob_store.list !db ~cursor:"not-a-cursor!" ());
  Sqlite_store.set_fail_query !db "database is locked";
  out_list_result "list.query_fail" (Blob_store.list !db ());
  dump_log "list.misc";
  (* malformed rows: dropped after query; NULL created excluded
     only when an anchor condition is present *)
  Sqlite_store.seed_row !db
    [
      Some (id_of 409); Some "ses_a"; Some (String.make 64 'd'); None;
      Some "1"; None; None; None; None; None; Some "500"; Some "500";
    ];
  Sqlite_store.seed_row !db
    [
      Some (id_of 410); Some "ses_a"; Some (String.make 64 'e');
      Some "image/png"; Some "1"; None; None; None; None; None; None;
      Some "500";
    ];
  out_list_result "list.malformed" (Blob_store.list !db ~limit:3 ());
  let anchor_cursor =
    Blob_store.cursor_of_anchor
      {
        session_id = None;
        mime = None;
        time = "10000";
        id = id_of 1;
        previous = false;
      }
  in
  out_list_result "list.malformed_anchor"
    (Blob_store.list !db ~limit:3 ~cursor:anchor_cursor ());
  dump_state "list.end"

(* --- update / remove --- *)

let update_remove_section () =
  reset ();
  Sqlite_store.set_now 1700000003000L;
  script_ids [ 501; 502; 503 ];
  out_info_result "upd.write1"
    (Blob_store.write !db "blobs" ~name:"one.txt" "update me");
  out_info_result "upd.write2" (Blob_store.write !db "blobs" "shared bytes");
  out_info_result "upd.write3" (Blob_store.write !db "blobs" "shared bytes");
  out_info_result "upd.noop" (Blob_store.update !db (id_of 501) ());
  out_info_result "upd.noop_missing" (Blob_store.update !db (id_of 999) ());
  Sqlite_store.set_now 1700000004000L;
  out_info_result "upd.name"
    (Blob_store.update !db (id_of 501) ~name:"renamed.txt" ());
  out_info_result "upd.name_empty"
    (Blob_store.update !db (id_of 501) ~name:"" ());
  out_info_result "upd.metadata"
    (Blob_store.update !db (id_of 501)
       ~metadata:(Json.Object [ ("k", Json.Number "1.50"); ("s", Json.String "v\n") ])
       ());
  out_info_result "upd.metadata_null"
    (Blob_store.update !db (id_of 501) ~metadata:Json.Null ());
  out_info_result "upd.both"
    (Blob_store.update !db (id_of 501) ~name:"both.txt"
       ~metadata:(Json.Array [ Json.Bool true ]) ());
  out_info_result "upd.missing"
    (Blob_store.update !db (id_of 999) ~name:"x" ());
  Sqlite_store.set_fail_exec !db "readonly database";
  out_info_result "upd.exec_fail"
    (Blob_store.update !db (id_of 501) ~name:"nope" ());
  dump_state "upd";
  (* remove *)
  out_unit_result "rm.missing" (Blob_store.remove !db "blobs" (id_of 999));
  Sqlite_store.seed_ref !db (id_of 501);
  out_unit_result "rm.in_use" (Blob_store.remove !db "blobs" (id_of 501));
  dump_state "rm.in_use";
  out_unit_result "rm.shared" (Blob_store.remove !db "blobs" (id_of 502));
  dump_state "rm.shared";
  out_unit_result "rm.last_shared" (Blob_store.remove !db "blobs" (id_of 503));
  dump_state "rm.last_shared";
  (* invalid hash row: file at traversal path untouched *)
  seed_row ~id:(id_of 510) ~hash:"../escape" ~mime:"text/plain" ~bytes:"1"
    ~created:"1" ~updated:"1" ();
  seed_file "escape" "escaped" 0o644;
  out_unit_result "rm.bad_hash" (Blob_store.remove !db "blobs" (id_of 510));
  dump_state "rm.bad_hash";
  (* ref query failure falls through to removal *)
  script_ids [ 511 ];
  out_info_result "rm.write511" (Blob_store.write !db "blobs" "ref fail");
  Sqlite_store.set_fail_query !db "database is locked";
  out_unit_result "rm.ref_query_fail" (Blob_store.remove !db "blobs" (id_of 511));
  dump_state "rm.ref_query_fail";
  (* DELETE failure is ignored; row remains so file is kept *)
  script_ids [ 512 ];
  out_info_result "rm.write512" (Blob_store.write !db "blobs" "delete fail");
  Sqlite_store.set_fail_exec !db "readonly database";
  out_unit_result "rm.delete_fail" (Blob_store.remove !db "blobs" (id_of 512));
  dump_state "rm.delete_fail";
  (* hash query failure: unlink anyway *)
  script_ids [ 513 ];
  out_info_result "rm.write513" (Blob_store.write !db "blobs" "hash query fail");
  Sqlite_store.set_fail_query_after !db 2 "database is locked";
  out_unit_result "rm.hash_query_fail"
    (Blob_store.remove !db "blobs" (id_of 513));
  dump_state "rm.hash_query_fail";
  (* commit failure: row restored, file already unlinked *)
  script_ids [ 514 ];
  out_info_result "rm.write514" (Blob_store.write !db "blobs" "commit fail");
  Sqlite_store.set_fail_commit !db "commit failed";
  out_unit_result "rm.commit_fail" (Blob_store.remove !db "blobs" (id_of 514));
  dump_state "rm.commit_fail";
  (* begin failure: nothing changes *)
  script_ids [ 515 ];
  out_info_result "rm.write515" (Blob_store.write !db "blobs" "begin fail");
  Sqlite_store.set_fail_begin !db "database is locked";
  out_unit_result "rm.begin_fail" (Blob_store.remove !db "blobs" (id_of 515));
  dump_state "rm.begin_fail"


(* --- pure surface, second wave (AD12) --- *)

let pure2 () =
  reset ();
  out "err2.not_found_empty" (Blob_store.error_message (Blob_store.Not_found ""));
  out "err2.not_found_binary"
    (Blob_store.error_message (Blob_store.Not_found "a\x00b\xff\n"));
  out "err2.in_use_empty" (Blob_store.error_message (Blob_store.In_use ""));
  out "err2.unavailable_binary"
    (Blob_store.error_message (Blob_store.Unavailable "\x01\x7f\x80"));
  let hash64 = String.make 64 'a' in
  List.iteri
    (fun i value ->
      out_bool (Printf.sprintf "is_hash2[%d]" i) (Blob_store.is_hash value))
    [
      String.make 63 'a' ^ "/";
      String.make 63 'a' ^ ":";
      String.make 63 'a' ^ "`";
      String.make 63 'a' ^ "g";
      "/" ^ String.make 63 'a';
      String.make 64 '9';
      String.make 64 '\x00';
    ];
  List.iteri
    (fun i value ->
      out_bool (Printf.sprintf "is_id2[%d]" i) (Blob_store.is_id value))
    [
      "blob_" ^ String.make 12 'a' ^ String.make 13 'a' ^ "[";
      "blob_" ^ String.make 12 'a' ^ String.make 13 'a' ^ "`";
      "blob_" ^ String.make 12 'a' ^ String.make 13 'a' ^ "{";
      "blob_" ^ String.make 12 'a' ^ String.make 13 'a' ^ "@";
      "blob_" ^ String.make 12 'a' ^ String.make 13 'a' ^ "/";
      "blob_" ^ String.make 11 'a' ^ "/" ^ String.make 14 'a';
      "blob_" ^ String.make 11 'a' ^ ":" ^ String.make 14 'a';
      "blob_" ^ String.make 11 'a' ^ "`" ^ String.make 14 'a';
      "blob_" ^ String.make 12 '9' ^ String.make 14 '9';
      "BLOB_" ^ String.make 12 'a' ^ String.make 14 'a';
    ];
  List.iteri
    (fun i mime ->
      out (Printf.sprintf "kind2[%d]" i) (Blob_store.kind_of_mime mime))
    [
      "image//x"; "video/"; "audio"; "audiovisual/x"; "image\x00/png";
      "video\x00"; "IMAGE/"; "image/png;level=1";
    ];
  (* base64url encode at every length 0..40, patterned bytes *)
  for n = 0 to 40 do
    let s = String.init n (fun i -> Char.chr ((i * 37 + 11) mod 256)) in
    out (Printf.sprintf "b64enc2[%d]" n) (Blob_store.base64url_encode s)
  done;
  List.iteri
    (fun i value ->
      out_opt (Printf.sprintf "b64dec2[%d]" i)
        (Blob_store.base64url_decode value))
    [
      "Zh"; "Zm9"; "Zm/"; "Zm+"; "YWI="; "YWJjZA"; "YWJjZA=="; "-"; "_";
      "--"; "__"; "A-"; "A_"; "zzzz"; "ZZZZ"; "0123456789-_"; "Zm9vYg";
      "Zm9vYg=="; "...."; "Zm9v\x00"; "e"; "ee"; "eee"; "eeee"; "eeeee";
    ];
  let anchor session_id mime time id previous : Blob_store.anchor =
    { session_id; mime; time; id; previous }
  in
  List.iteri
    (fun i value ->
      out (Printf.sprintf "cursor_of2[%d]" i)
        (Blob_store.cursor_of_anchor value))
    [
      anchor (Some "s\x00\xff") (Some "\xc3\xa9") "007" (id_of 3) false;
      anchor None None "+5" (id_of 3) true;
      anchor None None "0x10" "not-an-id" false;
      anchor (Some "ses") None "-0" (id_of 3) false;
      anchor None (Some "image/png") "4611686018427387903" (id_of 3) true;
    ];
  let cursor_texts2 =
    [
      "{\"sessionID\":\"first\",\"sessionID\":\"second\",\"time\":5,\"id\":\""
      ^ id_of 3 ^ "\",\"direction\":\"next\"}";
      "{\"time\":5,\"id\":\"" ^ id_of 3 ^ "\",\"id\":\"" ^ id_of 4
      ^ "\",\"direction\":\"next\"}";
      "{\"time\":5,\"id\":\"" ^ id_of 3
      ^ "\",\"direction\":\"previous\",\"direction\":\"next\"}";
      "{\"sessionID\":true,\"mime\":[\"x\"],\"time\":5,\"id\":\"" ^ id_of 3
      ^ "\",\"direction\":\"next\"}";
      "{\"sessionID\":{\"a\":1},\"mime\":42,\"time\":5,\"id\":\"" ^ id_of 3
      ^ "\",\"direction\":\"next\"}";
      "{\"time\":5,\"id\":42,\"direction\":\"next\"}";
      "{\"time\":5,\"id\":null,\"direction\":\"next\"}";
      "{\"time\":5,\"id\":\"" ^ id_of 3 ^ "\",\"direction\":true}";
      "{\"time\":5,\"id\":\"" ^ id_of 3 ^ "\",\"direction\":null}";
      "{\"time\":5,\"id\":\"" ^ id_of 3 ^ "\",\"direction\":\"\"}";
      "{\"time\":5,\"id\":\"" ^ id_of 3 ^ "\",\"direction\":\"previous \"}";
      "{\"time\":true,\"id\":\"" ^ id_of 3 ^ "\",\"direction\":\"next\"}";
      "{\"time\":null,\"id\":\"" ^ id_of 3 ^ "\",\"direction\":\"next\"}";
      "{\"time\":[5],\"id\":\"" ^ id_of 3 ^ "\",\"direction\":\"next\"}";
      "{\"time\":{},\"id\":\"" ^ id_of 3 ^ "\",\"direction\":\"next\"}";
      "{\"time\":-4611686018427387904,\"id\":\"" ^ id_of 3
      ^ "\",\"direction\":\"next\"}";
      "{\"time\":-4611686018427387905,\"id\":\"" ^ id_of 3
      ^ "\",\"direction\":\"next\"}";
      "{\"time\":0.0,\"id\":\"" ^ id_of 3 ^ "\",\"direction\":\"next\"}";
      "{\"time\":1E2,\"id\":\"" ^ id_of 3 ^ "\",\"direction\":\"next\"}";
      "{\"time\":-1e-3,\"id\":\"" ^ id_of 3 ^ "\",\"direction\":\"next\"}";
      "{\"sessionID\":\"\",\"mime\":\"\",\"time\":5,\"id\":\"" ^ id_of 3
      ^ "\",\"direction\":\"next\"}";
      "true";
      "42";
      "[]";
      "{\"time\":5,\"id\":\"" ^ id_of 3 ^ "\",\"direction\":\"next\"} x";
      "\xef\xbb\xbf{\"time\":5,\"id\":\"" ^ id_of 3
      ^ "\",\"direction\":\"next\"}";
      "{\"time\":5,\"id\":\"" ^ id_of 3
      ^ "\",\"direction\":\"next\",\"extra\":{\"time\":9,\"id\":\"x\"}}";
    ]
  in
  List.iteri
    (fun i text ->
      out_anchor_result
        (Printf.sprintf "anchor_of2[%d]" i)
        (Blob_store.anchor_of_cursor (Blob_store.base64url_encode text)))
    cursor_texts2;
  out_row_opt "row_of2.all_empty"
    (Blob_store.row_of
       [
         Some ""; Some ""; Some ""; Some ""; Some ""; Some ""; Some "";
         Some ""; Some ""; Some ""; Some ""; Some "";
       ]);
  out_row_opt "row_of2.required_only"
    (Blob_store.row_of
       [
         Some (id_of 8); None; Some hash64; Some "text/plain"; Some "0";
         None; None; None; None; None; Some "0"; Some "0";
       ]);
  let mkrow ?session_id ?name ?width ?height ?duration_ms ?metadata ~mime
      () : Blob_store.row =
    {
      id = id_of 7;
      session_id;
      hash = hash64;
      mime;
      bytes = "12";
      name;
      width;
      height;
      duration_ms;
      metadata;
      created = "100";
      updated = "200";
    }
  in
  let infos2 =
    [
      mkrow ~mime:"text/plain" ~metadata:"{\"a\":{\"a\":1,\"a\":2}}" ();
      mkrow ~mime:"text/plain" ~metadata:"1e400" ();
      mkrow ~mime:"text/plain" ~metadata:"-0" ();
      mkrow ~mime:"text/plain" ~metadata:"0.10" ();
      mkrow ~mime:"text/plain" ~metadata:"true" ();
      mkrow ~mime:"text/plain" ~metadata:"[]" ();
      mkrow ~mime:"text/plain" ~metadata:"{}" ();
      mkrow ~mime:"image/png" ~width:"" ~height:"" ();
      mkrow ~mime:"audio/mpeg" ~duration_ms:"" ();
      { (mkrow ~mime:"text/plain" ()) with bytes = "-1" };
      { (mkrow ~mime:"text/plain" ()) with bytes = "99999999999999999999" };
      { (mkrow ~mime:"text/plain" ()) with created = "abc"; updated = "" };
      mkrow ~mime:"text/plain" ~name:"\xc3\xa9\xf0\x9f\x98\x80" ();
      mkrow ~mime:"text/plain" ~session_id:"s\"\\\x01" ();
      mkrow ~mime:"video/mp4" ~width:"0" ~height:"0" ~duration_ms:"0" ();
    ]
  in
  List.iteri
    (fun i row ->
      out (Printf.sprintf "info2[%d]" i)
        (Json.to_string (Blob_store.info_of_row row)))
    infos2;
  List.iteri
    (fun i (a, b) ->
      out (Printf.sprintf "concat2[%d]" i) (Filename.concat a b))
    [
      ("a", ""); ("", ""); ("//", "h"); ("a/b/", ""); ("/a", "b");
      ("a", "."); ("a", "..");
    ];
  List.iteri
    (fun i a -> out (Printf.sprintf "dirname2[%d]" i) (Filename.dirname a))
    [ "//"; "a//"; "///a"; "./a"; "a/./b"; "../.."; "a/b/.."; "./"; "//a//b" ];
  out "sql_text2.all_bytes"
    (Sqlite_store.sql_text (String.init 256 Char.chr));
  out "sql_text_opt2.empty" (Sqlite_store.sql_text_opt (Some ""));
  Message.Identifier.set_script [ "short"; ""; "a\x00b" ];
  out "create_id2[0]" (Blob_store.create_id ());
  out "create_id2[1]" (Blob_store.create_id ());
  out "create_id2[2]" (Blob_store.create_id ())


(* --- stage / write / content, second wave (AD12) --- *)

let stage2_section () =
  reset ();
  script_ids (List.init 30 (fun i -> 700 + i));
  out_str_result "stage2.double_slash" (Blob_store.stage "a//b" "ds data");
  out_str_result "stage2.dot_prefix" (Blob_store.stage "./blobs2" "dp data");
  out_str_result "stage2.dot_suffix" (Blob_store.stage "blobs2/." "dsu data");
  out_str_result "stage2.deep" (Blob_store.stage "x/y/z/w" "deep data");
  out_str_result "stage2.trail_double" (Blob_store.stage "trail//" "td data");
  out_str_result "stage2.same_via_spelling"
    (Blob_store.stage "a/b" "ds data");
  out_str_result "stage2.parent" (Blob_store.stage "blobs2/.." "parent data");
  dump_state "stage2.spellings";
  (* existing target modes become read-only *)
  let hash0 = hash_of "mode zero" in
  seed_file ("blobs/" ^ hash0) "mode zero" 0o000;
  out_str_result "stage2.mode_zero" (Blob_store.stage "blobs" "mode zero");
  let hash7 = hash_of "mode seven" in
  seed_file ("blobs/" ^ hash7) "mode seven" 0o777;
  out_str_result "stage2.mode_seven" (Blob_store.stage "blobs" "mode seven");
  dump_state "stage2.modes";
  (* part path pre-existing as a directory *)
  script_ids [ 731 ];
  seed_dir ("parts/" ^ id_of 731 ^ ".part") 0o755;
  out_str_result "stage2.part_dir" (Blob_store.stage "parts" "pd data");
  dump_state "stage2.part_dir";
  (* sha256 padding-boundary lengths *)
  script_ids (List.init 12 (fun i -> 740 + i));
  List.iteri
    (fun i n ->
      let bytes = String.init n (fun j -> Char.chr ((j * 31 + 7) mod 256)) in
      out_str_result
        (Printf.sprintf "stage2.sha_len[%d]" n)
        (Blob_store.stage "blobs" bytes);
      ignore i)
    [ 55; 56; 57; 63; 64; 65; 119; 120; 127; 128; 129 ];
  dump_state "stage2.sha";
  seed_file "afile" "x" 0o644;
  out_str_result "stage2.under_file_deep"
    (Blob_store.stage "afile/sub/deep" "ufd data");
  dump_state "stage2.under_file_deep"

let write2_section () =
  reset ();
  Sqlite_store.set_now 1700000005000L;
  script_ids (List.init 30 (fun i -> 800 + i));
  out_info_result "write2.dir_empty" (Blob_store.write !db "" "de data");
  out_info_result "write2.dir_dot" (Blob_store.write !db "." "dd data");
  out_info_result "write2.dir_slash" (Blob_store.write !db "slash/" "ds data");
  out_info_result "write2.dir_dot_prefix"
    (Blob_store.write !db "./wblobs" "wdp data");
  out_info_result "write2.dir_double" (Blob_store.write !db "w//blobs" "wdb data");
  out_info_result "write2.dir_parent"
    (Blob_store.write !db "wblobs/.." "wpar data");
  out_info_result "write2.claimed_empty"
    (Blob_store.write !db "blobs" ~mime:"" "ce data");
  out_info_result "write2.quoted_session_name"
    (Blob_store.write !db "blobs" ~session_id:"s'\"\n" ~name:"n'\"\xc3\xa9"
       "qs data");
  let png64 =
    unhex "89504e470d0a1a0a" ^ String.make 56 'p'
  in
  out_info_result "write2.png64" (Blob_store.write !db "blobs" png64);
  out_info_result "write2.png65" (Blob_store.write !db "blobs" (png64 ^ "q"));
  let long = String.init 10000 (fun i -> Char.chr (i mod 251)) in
  out_info_result "write2.long" (Blob_store.write !db "blobs" long);
  out_info_result "write2.same_diff_claimed"
    (Blob_store.write !db "blobs" ~mime:"video/mp4" "ce data");
  dump_state "write2.basic";
  (* publish onto a pre-existing directory / stale file: the
     part is dropped and the write still succeeds *)
  let hash_dir = hash_of "dir publish" in
  seed_dir ("blobs/" ^ hash_dir) 0o755;
  out_info_result "write2.publish_dir"
    (Blob_store.write !db "blobs" "dir publish");
  let hash_stale = hash_of "stale publish" in
  seed_file ("blobs/" ^ hash_stale) "stale content" 0o644;
  out_info_result "write2.publish_stale"
    (Blob_store.write !db "blobs" "stale publish");
  dump_state "write2.publish";
  out_content_result "content2.stale" (fun () ->
      Blob_store.content !db "blobs" (id_of 813) ());
  (* duplicate id, same bytes: INSERT fails, file stays *)
  script_ids [ 800 ];
  out_info_result "write2.dup_id_same"
    (Blob_store.write !db "blobs" "de data");
  dump_state "write2.dup_id_same";
  (* clock edges through Int64.to_int *)
  script_ids [ 820; 821; 822; 823 ];
  Sqlite_store.set_now 4611686018427387904L;
  out_info_result "write2.now_2_62" (Blob_store.write !db "blobs" "now a");
  Sqlite_store.set_now (-4611686018427387904L);
  out_info_result "write2.now_neg_2_62" (Blob_store.write !db "blobs" "now b");
  Sqlite_store.set_now 9223372036854775807L;
  out_info_result "write2.now_max_i64" (Blob_store.write !db "blobs" "now c");
  Sqlite_store.set_now (-9223372036854775808L);
  out_info_result "write2.now_min_i64" (Blob_store.write !db "blobs" "now d");
  dump_state "write2.clock";
  (* get / find_row with duplicate and malformed-first rows *)
  seed_row ~id:(id_of 830) ~hash:(String.make 64 'a') ~mime:"text/first"
    ~bytes:"1" ~created:"1" ~updated:"1" ();
  seed_row ~id:(id_of 830) ~hash:(String.make 64 'b') ~mime:"text/second"
    ~bytes:"2" ~created:"2" ~updated:"2" ();
  out_info_result "get2.dup" (Blob_store.get !db (id_of 830));
  Sqlite_store.seed_row !db
    [
      Some (id_of 831); None; Some (String.make 64 'c'); None; Some "1";
      None; None; None; None; None; Some "1"; Some "1";
    ];
  seed_row ~id:(id_of 831) ~hash:(String.make 64 'd') ~mime:"text/valid"
    ~bytes:"1" ~created:"1" ~updated:"1" ();
  out_info_result "get2.malformed_first" (Blob_store.get !db (id_of 831));
  out_info_result "get2.empty_id" (Blob_store.get !db "");
  out_info_result "get2.quoted_id" (Blob_store.get !db "a'b\x00");
  dump_log "get2";
  (* content: bytes-field grammar and range edges *)
  let seed_content n bytes_field content =
    let hash = hash_of content in
    seed_row ~id:(id_of n) ~hash ~mime:"text/plain" ~bytes:bytes_field
      ~created:"7" ~updated:"8" ();
    seed_file ("blobs/" ^ hash) content 0o400
  in
  seed_content 840 "007" "seven77";
  out_content_result "content2.bytes_007" (fun () ->
      Blob_store.content !db "blobs" (id_of 840) ());
  seed_content 841 "+5" "five5";
  out_content_result "content2.bytes_plus" (fun () ->
      Blob_store.content !db "blobs" (id_of 841) ());
  seed_content 842 "0x5" "five5x";
  out_content_result "content2.bytes_hex" (fun () ->
      Blob_store.content !db "blobs" (id_of 842) ());
  seed_content 843 "5_0" (String.make 60 'u');
  out_content_result "content2.bytes_underscore" (fun () ->
      Blob_store.content !db "blobs" (id_of 843) ());
  seed_content 844 " 5" "five5y";
  out_content_result "content2.bytes_space" (fun () ->
      Blob_store.content !db "blobs" (id_of 844) ());
  seed_content 845 "" "emptyb";
  out_content_result "content2.bytes_empty" (fun () ->
      Blob_store.content !db "blobs" (id_of 845) ());
  seed_content 846 "0" "nonempty";
  out_content_result "content2.bytes_zero" (fun () ->
      Blob_store.content !db "blobs" (id_of 846) ());
  seed_content 847 "3" "longer-content";
  out_content_result "content2.bytes_truncate" (fun () ->
      Blob_store.content !db "blobs" (id_of 847) ());
  seed_content 848 "4611686018427387903" "huge";
  out_content_result "content2.bytes_huge" (fun () ->
      Blob_store.content !db "blobs" (id_of 848) ());
  out_content_result "content2.range_huge_length" (fun () ->
      Blob_store.content !db "blobs" (id_of 840)
        ~range:(0, 4611686018427387903) ());
  out_content_result "content2.range_huge_offset" (fun () ->
      Blob_store.content !db "blobs" (id_of 840)
        ~range:(4611686018427387903, 5) ());
  out_content_result "content2.range_at_end" (fun () ->
      Blob_store.content !db "blobs" (id_of 840) ~range:(7, 5) ());
  out_content_result "content2.range_zero_beyond" (fun () ->
      Blob_store.content !db "blobs" (id_of 840) ~range:(100, 0) ());
  out_content_result "content2.range_big_alloc" (fun () ->
      Blob_store.content !db "blobs" (id_of 840) ~range:(2, 100000) ());
  out_content_result "content2.dir_slash" (fun () ->
      Blob_store.content !db "blobs/" (id_of 840) ());
  out_content_result "content2.dir_dot_suffix" (fun () ->
      Blob_store.content !db "blobs/." (id_of 840) ());
  dump_state "content2"


(* --- list / update / remove, second wave (AD12) --- *)

let list2_section () =
  reset ();
  out_list_result "list2.empty" (Blob_store.list !db ());
  out_list_result "list2.empty_limit1" (Blob_store.list !db ~limit:1 ());
  let seed n session mime created =
    seed_row ?session_id:session ~id:(id_of n)
      ~hash:(Printf.sprintf "%064x" n) ~mime ~bytes:"1" ~created
      ~updated:created ()
  in
  seed 901 (Some "") "image/png" "100";
  seed 902 None "image/png" "100";
  seed 903 (Some "ses_%_") "text/%_" "200";
  seed 904 (Some "ses_'") "text/plain" "200";
  seed 905 None "image/png" "abc";
  seed 906 None "image/png" "12x";
  seed 907 None "image/png" " 12";
  seed 908 None "image/png" "+12";
  seed 909 None "image/png" "-5";
  seed 910 None "image/png" "";
  seed 911 None "image/png" "99999999999999999999999";
  seed 912 None "image/png" "100";
  seed 912 None "image/jpeg" "100";
  out_list_result "list2.all" (Blob_store.list !db ());
  out_list_result "list2.limit1" (Blob_store.list !db ~limit:1 ());
  out_list_result "list2.limit_neg5" (Blob_store.list !db ~limit:(-5) ());
  out_list_result "list2.session_empty"
    (Blob_store.list !db ~session_id:"" ());
  out_list_result "list2.session_wildcards"
    (Blob_store.list !db ~session_id:"ses_%_" ());
  out_list_result "list2.session_quote"
    (Blob_store.list !db ~session_id:"ses_'" ());
  out_list_result "list2.mime_percent" (Blob_store.list !db ~mime:"text/%" ());
  out_list_result "list2.mime_underscore"
    (Blob_store.list !db ~mime:"text/%_" ());
  out_list_result "list2.mime_binary"
    (Blob_store.list !db ~mime:"image/\x00" ());
  dump_log "list2.filters";
  let anchor_cursor time id previous =
    Blob_store.cursor_of_anchor
      { session_id = None; mime = None; time; id; previous }
  in
  out_list_result "list2.anchor_hex_time"
    (Blob_store.list !db ~limit:3 ~cursor:(anchor_cursor "0x10" (id_of 1) false) ());
  out_list_result "list2.anchor_plus_time"
    (Blob_store.list !db ~limit:3
       ~cursor:(anchor_cursor "+100" (id_of 901) false) ());
  out_list_result "list2.anchor_007_time"
    (Blob_store.list !db ~limit:3
       ~cursor:(anchor_cursor "007" (id_of 1) false) ());
  out_list_result "list2.anchor_neg_time"
    (Blob_store.list !db ~limit:3
       ~cursor:(anchor_cursor "-5" (id_of 1) false) ());
  out_list_result "list2.anchor_absent_id"
    (Blob_store.list !db ~limit:3
       ~cursor:(anchor_cursor "100" (id_of 999) false) ());
  out_list_result "list2.anchor_previous_top"
    (Blob_store.list !db ~limit:3
       ~cursor:(anchor_cursor "99999999999999999999999" (id_of 911) true) ());
  out_list_result "list2.anchor_previous_mid"
    (Blob_store.list !db ~limit:2
       ~cursor:(anchor_cursor "100" (id_of 901) true) ());
  dump_log "list2.anchors";
  (* NULL id / NULL mime rows under filters and anchors *)
  Sqlite_store.seed_row !db
    [
      None; Some "ses_a"; Some (String.make 64 'f'); Some "image/png";
      Some "1"; None; None; None; None; None; Some "600"; Some "600";
    ];
  Sqlite_store.seed_row !db
    [
      Some (id_of 920); Some "ses_a"; Some (String.make 64 'e'); None;
      Some "1"; None; None; None; None; None; Some "700"; Some "700";
    ];
  out_list_result "list2.null_rows" (Blob_store.list !db ~limit:4 ());
  out_list_result "list2.null_rows_session"
    (Blob_store.list !db ~session_id:"ses_a" ());
  out_list_result "list2.null_rows_previous"
    (Blob_store.list !db ~limit:4
       ~cursor:(anchor_cursor "0" (id_of 1) true) ());
  dump_state "list2.end"

let update_remove2_section () =
  reset ();
  Sqlite_store.set_now 1700000006000L;
  script_ids [ 1001; 1002; 1003; 1004; 1005; 1006 ];
  out_info_result "upd2.write1"
    (Blob_store.write !db "blobs" ~name:"one.txt" "upd2 one");
  out_info_result "upd2.write2" (Blob_store.write !db "blobs" "upd2 two");
  out_info_result "upd2.meta_string"
    (Blob_store.update !db (id_of 1001) ~metadata:(Json.String "v\x00\xc3\xa9") ());
  out_info_result "upd2.meta_number"
    (Blob_store.update !db (id_of 1001) ~metadata:(Json.Number "1e400") ());
  out_info_result "upd2.meta_bool"
    (Blob_store.update !db (id_of 1001) ~metadata:(Json.Bool false) ());
  out_info_result "upd2.meta_dup"
    (Blob_store.update !db (id_of 1001)
       ~metadata:
         (Json.Object [ ("a", Json.Number "1"); ("a", Json.Number "2") ])
       ());
  out_info_result "upd2.name_quoted"
    (Blob_store.update !db (id_of 1001) ~name:"n'\"\n\x00" ());
  Sqlite_store.seed_row !db
    [
      Some (id_of 1010); None; Some (String.make 64 'a'); None; Some "1";
      None; None; None; None; None; Some "1"; Some "1";
    ];
  out_info_result "upd2.malformed_row"
    (Blob_store.update !db (id_of 1010) ~name:"x" ());
  Sqlite_store.set_fail_query !db "database is locked";
  out_info_result "upd2.exec_ok_get_fail"
    (Blob_store.update !db (id_of 1001) ~name:"after" ());
  Sqlite_store.set_fail_query !db "database is locked";
  out_info_result "upd2.noop_query_fail"
    (Blob_store.update !db (id_of 1001) ());
  Sqlite_store.set_now 4611686018427387904L;
  out_info_result "upd2.now_edge"
    (Blob_store.update !db (id_of 1001) ~name:"edge" ());
  out_info_result "upd2.quoted_id"
    (Blob_store.update !db "a'b" ~name:"x" ());
  dump_state "upd2";
  (* remove second wave *)
  Sqlite_store.seed_ref !db (id_of 999);
  Sqlite_store.seed_ref !db (id_of 1002);
  Sqlite_store.seed_ref !db (id_of 1002);
  out_unit_result "rm2.other_refs_ok"
    (Blob_store.remove !db "blobs" (id_of 1001));
  out_unit_result "rm2.multi_ref" (Blob_store.remove !db "blobs" (id_of 1002));
  dump_state "rm2.refs";
  let hash_missing = hash_of "missing file" in
  seed_row ~id:(id_of 1020) ~hash:hash_missing ~mime:"text/plain" ~bytes:"1"
    ~created:"1" ~updated:"1" ();
  out_unit_result "rm2.file_missing"
    (Blob_store.remove !db "blobs" (id_of 1020));
  let hash_dir = hash_of "dir file" in
  seed_row ~id:(id_of 1021) ~hash:hash_dir ~mime:"text/plain" ~bytes:"1"
    ~created:"1" ~updated:"1" ();
  seed_dir ("blobs/" ^ hash_dir) 0o755;
  out_unit_result "rm2.file_is_dir"
    (Blob_store.remove !db "blobs/" (id_of 1021));
  dump_state "rm2.file_shapes";
  out_info_result "rm2.write1003" (Blob_store.write !db "blobs" "rm2 three");
  Sqlite_store.seed_ref !db (id_of 1003);
  Sqlite_store.set_fail_commit !db "commit failed";
  out_unit_result "rm2.commit_fail_in_use"
    (Blob_store.remove !db "blobs" (id_of 1003));
  out_info_result "rm2.write1004" (Blob_store.write !db "blobs" "rm2 four");
  Sqlite_store.set_fail_query_after !db 1 "database is locked";
  out_unit_result "rm2.find_row_fail"
    (Blob_store.remove !db "blobs" (id_of 1004));
  dump_state "rm2.failures";
  out_unit_result "rm2.malformed_row"
    (Blob_store.remove !db "blobs" (id_of 1010));
  seed_row ~id:"a'b" ~hash:(String.make 64 'b') ~mime:"text/plain" ~bytes:"1"
    ~created:"1" ~updated:"1" ();
  out_unit_result "rm2.quoted_id" (Blob_store.remove !db "blobs" "a'b");
  out_unit_result "rm2.dir_empty" (Blob_store.remove !db "" (id_of 999));
  dump_state "rm2.end"

(* --- release / reclaim (last: starts the reclaim thread) --- *)

let release_section () =
  reset ();
  let kept = hash_of "kept bytes" in
  let gone = hash_of "gone bytes" in
  let gone2 = hash_of "gone2 bytes" in
  seed_row ~id:(id_of 601) ~hash:kept ~mime:"text/plain" ~bytes:"10"
    ~created:"1" ~updated:"1" ();
  seed_file ("blobs/" ^ kept) "kept bytes" 0o400;
  seed_file ("blobs/" ^ gone) "gone bytes" 0o400;
  seed_file ("blobs/" ^ gone2) "gone2 bytes" 0o400;
  seed_file "blobs/not-a-hash" "stray" 0o644;
  dump_state "rel.before";
  Blob_store.release !db "blobs" [ kept; gone; "not-a-hash"; gone ];
  out_raw "rel.released" "done";
  Blob_store.flush_released !db "blobs";
  dump_state "rel.flush1";
  (* query failure inside reclaim: hash re-added, next flush wins *)
  Blob_store.release !db "blobs" [ gone2 ];
  Sqlite_store.set_fail_query !db "database is locked";
  out_raw "rel.flush_fail_raised"
    (try Blob_store.flush_released !db "blobs"; "no" with Exit -> "exit");
  dump_state "rel.flush_fail";
  Blob_store.flush_released !db "blobs";
  dump_state "rel.flush2";
  (* empty release / flush *)
  Blob_store.release !db "blobs" [];
  Blob_store.flush_released !db "blobs";
  dump_state "rel.empty";
  (* begin failure inside reclaim transaction *)
  let gone3 = hash_of "gone3 bytes" in
  seed_file ("blobs/" ^ gone3) "gone3 bytes" 0o400;
  Blob_store.release !db "blobs" [ gone3 ];
  Sqlite_store.set_fail_begin !db "database is locked";
  Blob_store.flush_released !db "blobs";
  dump_state "rel.begin_fail";
  Blob_store.flush_released !db "blobs";
  dump_state "rel.begin_retry";
  (* second wave: commit failure re-adds, odd hashes/files *)
  let gone4 = hash_of "gone4 bytes" in
  seed_file ("blobs/" ^ gone4) "gone4 bytes" 0o400;
  Blob_store.release !db "blobs" [ gone4 ];
  Sqlite_store.set_fail_commit !db "commit failed";
  Blob_store.flush_released !db "blobs";
  dump_state "rel2.commit_fail";
  Blob_store.flush_released !db "blobs";
  dump_state "rel2.commit_retry";
  let upper = String.uppercase_ascii (hash_of "upper bytes") in
  seed_file ("blobs/" ^ upper) "upper bytes" 0o400;
  Blob_store.release !db "blobs" [ upper ];
  Blob_store.flush_released !db "blobs";
  dump_state "rel2.upper_hash";
  let dir_hash = hash_of "dir hash" in
  seed_dir ("blobs/" ^ dir_hash) 0o755;
  Blob_store.release !db "blobs" [ dir_hash ];
  Blob_store.flush_released !db "blobs/";
  dump_state "rel2.dir_hash";
  let malformed_hash = hash_of "malformed kept" in
  Sqlite_store.seed_row !db
    [
      Some (id_of 602); None; Some malformed_hash; None; Some "1"; None;
      None; None; None; None; Some "1"; Some "1";
    ];
  seed_file ("blobs/" ^ malformed_hash) "malformed kept" 0o400;
  Blob_store.release !db "blobs" [ malformed_hash ];
  Blob_store.flush_released !db "blobs";
  dump_state "rel2.malformed_kept";
  let gone5 = hash_of "gone5 bytes" in
  seed_file ("blobs/" ^ gone5) "gone5 bytes" 0o400;
  Blob_store.release !db "blobs" [ gone5 ];
  Blob_store.release !db "blobs" [ gone5; gone5 ];
  Blob_store.flush_released !db "blobs";
  dump_state "rel2.double_release";
  let gone6 = hash_of "gone6 bytes" in
  seed_file ("blobs/" ^ gone6) "gone6 bytes" 0o400;
  Blob_store.release !db "blobs" [ gone6 ];
  Sqlite_store.set_fail_query !db "database is locked";
  out_raw "rel2.flush_fail_raised"
    (try Blob_store.flush_released !db "blobs"; "no" with Exit -> "exit");
  Blob_store.flush_released !db "blobs";
  dump_state "rel2.query_fail_not_readded";
  let absent = hash_of "absent bytes" in
  Blob_store.release !db "blobs" [ absent ];
  Blob_store.flush_released !db "blobs";
  dump_state "rel2.absent_file"

let () =
  pure ();
  pure2 ();
  stage_section ();
  stage2_section ();
  write_section ();
  write_fail_section ();
  write2_section ();
  list_section ();
  list2_section ();
  update_remove_section ();
  update_remove2_section ();
  release_section ()
