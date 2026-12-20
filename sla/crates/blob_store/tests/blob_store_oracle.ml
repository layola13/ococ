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
  dump_state "rel.begin_retry"

let () =
  pure ();
  stage_section ();
  write_section ();
  write_fail_section ();
  list_section ();
  update_remove_section ();
  release_section ()
