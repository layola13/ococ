(* Slice 30 differential driver (oracle side):
   skill_discovery (374 lines). Scenario-for-scenario
   mirror of slice30_skill_discovery_rattle.inc; probe
   scenarios from probe_skill_discovery.ml plus
   counterexample supplements. Prints hex so non-UTF8
   bytes are exact. Compile beside verbatim copies of
   cat-sla lib/json.ml, lib/global_paths.ml,
   lib/skill_discovery.ml plus verbatim-subset stubs
   config_discovery.ml, instructions.ml, http_engine.ml:
   ocamlc -w -a -thread -I +unix unix.cma threads.cma
     json.ml global_paths.ml config_discovery.ml
     instructions.ml http_engine.ml skill_discovery.ml
     oracle_main.ml
   where oracle_main.ml is this file plus
   let () = slice30_skill_discovery_run (). *)
module S30 = Skill_discovery

let s30_hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b

let s30_p l s = Printf.printf "%s %s\n%!" l (s30_hex s)
let s30_pb l b = s30_p l (string_of_bool b)
let s30_po l = function None -> s30_p l "<none>" | Some s -> s30_p l s

let s30_root = "/tmp/s30diff"

let rec s30_rm path =
  match (try Some (Unix.lstat path) with Unix.Unix_error _ -> None) with
  | None -> ()
  | Some info ->
      if info.Unix.st_kind = Unix.S_DIR then begin
        Array.iter (fun e -> s30_rm (path ^ "/" ^ e)) (Sys.readdir path);
        Unix.rmdir path
      end
      else Unix.unlink path

let s30_write path body =
  Global_paths.mkdir_p (Filename.dirname path);
  let ch = open_out_bin path in
  output_string ch body;
  close_out ch

let s30_read path =
  let ch = open_in_bin path in
  let s = really_input_string ch (in_channel_length ch) in
  close_in ch;
  s

(* Normalize the staging/backup token (pid-random) so tree
   listings are deterministic. *)
let s30_norm_token s =
  let buf = Buffer.create (String.length s) in
  let rec go i =
    if i < String.length s then
      if
        i + 5 <= String.length s
        && (String.sub s i 5 = ".tmp-" || String.sub s i 5 = ".old-")
      then begin
        Buffer.add_string buf (String.sub s i 5 ^ "TOKEN");
        let j = ref (i + 5) in
        while
          !j < String.length s
          && ((s.[!j] >= '0' && s.[!j] <= '9') || s.[!j] = '-')
        do
          incr j
        done;
        go !j
      end
      else begin
        Buffer.add_char buf s.[i];
        go (i + 1)
      end
  in
  go 0;
  Buffer.contents buf

let s30_tree () =
  let rec go rel path acc =
    match (try Some (Unix.lstat path) with Unix.Unix_error _ -> None) with
    | None -> acc
    | Some info -> (
        match info.Unix.st_kind with
        | Unix.S_DIR ->
            Array.fold_left
              (fun acc e -> go (rel ^ "/" ^ e) (path ^ "/" ^ e) acc)
              (("D " ^ rel) :: acc) (Sys.readdir path)
        | Unix.S_LNK -> ("L " ^ rel ^ "->" ^ Unix.readlink path) :: acc
        | _ -> ("F " ^ rel ^ "=" ^ s30_hex (s30_read path)) :: acc)
  in
  s30_norm_token
    (String.concat ";" (List.sort compare (go "." s30_root [])))

let s30_log () =
  let path =
    Sys.getenv "HOME" ^ "/.local/share/opencode/log/opencode.log"
  in
  match S30.read_file_opt path with None -> "<none>" | Some s -> s

type s30_resp =
  | S30Resp of int * string
  | S30None
  | S30Raise of string
  | S30RaiseSys of string

let s30_fetch_queue : s30_resp list ref = ref []
let s30_fetch_calls : string list ref = ref []

let s30_fetch ~url ~headers =
  s30_fetch_calls :=
    !s30_fetch_calls
    @ [ url ^ " [" ^ String.concat ","
          (List.map (fun (k, v) -> k ^ ":" ^ v) headers) ^ "]" ];
  match !s30_fetch_queue with
  | [] -> None
  | S30Resp (status, body) :: rest ->
      s30_fetch_queue := rest;
      Some (status, body)
  | S30None :: rest ->
      s30_fetch_queue := rest;
      None
  | S30Raise msg :: rest ->
      s30_fetch_queue := rest;
      failwith msg
  | S30RaiseSys msg :: rest ->
      s30_fetch_queue := rest;
      raise (Sys_error msg)

let s30_reset () =
  s30_rm s30_root;
  Global_paths.mkdir_p s30_root;
  Unix.chdir s30_root;
  Unix.putenv "HOME" (s30_root ^ "/home");
  Unix.putenv "OPENCODE_TEST_HOME" (s30_root ^ "/home");
  Unix.putenv "OPENCODE_DB" "opencode.db";
  Unix.putenv "TMPDIR" "/tmp";
  List.iter (fun k -> Unix.putenv k "")
    [ "XDG_DATA_HOME"; "XDG_CACHE_HOME"; "XDG_CONFIG_HOME";
      "XDG_STATE_HOME"; "OPENCODE_CONFIG_DIR" ];
  s30_fetch_queue := [];
  s30_fetch_calls := [];
  Http_engine.script := [];
  Http_engine.calls := []

let s30_exn f =
  try f ()
  with
  | Failure msg -> "raise:Failure:" ^ msg
  | Sys_error msg -> "raise:Sys_error:" ^ msg
  | Unix.Unix_error (e, _, _) ->
      "raise:Unix_error:" ^ Unix.error_message e
  | Invalid_argument msg -> "raise:Invalid_argument:" ^ msg
  | End_of_file -> "raise:End_of_file"

let s30_dirs dirs = "[" ^ String.concat "," dirs ^ "]"

let s30_state () =
  ";calls=[" ^ String.concat "," !s30_fetch_calls ^ "];http=["
  ^ String.concat ";" !Http_engine.calls ^ "];tree=" ^ s30_tree ()
  ^ ";log=" ^ s30_log ()

let s30_pull label cache url script =
  s30_fetch_queue := script;
  s30_fetch_calls := [];
  Http_engine.calls := [];
  let result =
    s30_exn (fun () ->
        "dirs=" ^ s30_dirs (S30.pull ~fetch:s30_fetch ~cache url))
  in
  s30_p label (result ^ s30_state ())

let s30_src cache base =
  cache ^ "/skills/" ^ S30.sha1_hex base

let slice30_skill_discovery_run () =
  s30_reset ();
  (* sha1_hex (MD5), origin, encode tables *)
  List.iteri
    (fun i s -> s30_p ("sha" ^ string_of_int i) (S30.sha1_hex s))
    [ ""; "abc"; "https://example.com/skills/"; String.make 55 'a';
      String.make 56 'a'; String.make 64 'a'; String.make 119 'b';
      "\x00\xff\xfe" ];
  List.iteri
    (fun i u -> s30_po ("origin" ^ string_of_int i) (S30.origin u))
    [ "https://Example.COM:8443/a/b?x#y"; "http://user:pass@Host/a";
      "http://a@b@c/"; "ftp://h"; "https:///path"; "https://";
      "https:/one"; "https:noslash"; "nocolon"; ": //h/"; "://h/";
      "a+b-c.d://H/"; "HTTP://H%41/"; "http://h:80:90/";
      "http://[::1]:8080/x"; "http://h?query"; "http://h#frag";
      "http://h/@at"; "http://@/x"; "http://h\\@evil/"; ""; "/";
      "http://h:80@evil/"; "http://h\x00x/"; "http://\xc3\xa9/";
      "a://h//double"; "http://h./"; "http://.h/" ];
  List.iteri
    (fun i u -> s30_p ("enc" ^ string_of_int i) (S30.encode_uri_component u))
    [ "abcXYZ019-_.~!*'()"; "a b"; "a/b?c#d"; "\xc3\xa9"; "\x00\xff";
      "\"<>\\^`{|}"; ""; "@:;="; "a+b"; "%20" ];
  (* Instructions safety tables *)
  List.iteri
    (fun i u -> s30_pb ("seg" ^ string_of_int i) (Instructions.is_safe_segment u))
    [ "foo"; ""; "."; ".."; "a/b"; "a\\b"; "a\x00b"; "..."; ".hidden";
      "a b"; "%2e%2e"; "SKILL.md" ];
  List.iteri
    (fun i u ->
      s30_pb ("rel" ^ string_of_int i) (Instructions.is_safe_relative_path u))
    [ "SKILL.md"; "a/b.txt"; ""; "."; ".."; "a/./b"; "a/../b"; "a//b";
      "/abs"; "a/"; "/"; "a\\b"; "a?b"; "a#b"; "a\x00b"; "a:b"; "C:/x";
      "C:x"; "a:b/c"; "%2e%2e/x"; "%2E/x"; "a%2fb"; "a%20b"; "%zz";
      "%2"; "%"; "a%"; "100%.txt"; "a+b/c-d_e.f"; "1:2"; "+a:b";
      ".a/b"; "a/.b" ];
  List.iteri
    (fun i (parent, child) ->
      s30_pb ("contains" ^ string_of_int i)
        (Instructions.contains_directory parent child))
    [ ("/a/b", "/a/b"); ("/a/b", "/a/b/c"); ("/a/b", "/a/bc");
      ("/a/b/", "/a/b/c"); ("/a/./b", "/a/b/c"); ("/a/x/../b", "/a/b");
      ("/", "/a"); ("/", "/"); ("rel", "rel/sub"); ("rel", "other");
      ("/a/b", "/a"); ("", "x"); ("/a//b", "/a/b/c") ];
  (* decode_index table *)
  let show_index i body =
    match S30.decode_index body with
    | None -> s30_p ("idx" ^ string_of_int i) "<none>"
    | Some skills ->
        s30_p ("idx" ^ string_of_int i)
          (String.concat ";"
             (List.map
                (fun (s : S30.index_skill) ->
                  s.name ^ "|"
                  ^ Option.value s.version ~default:"<none>"
                  ^ "|" ^ String.concat "," s.files)
                skills))
  in
  List.iteri show_index
    [ {|{"skills":[{"name":"a","files":["SKILL.md"]}]}|};
      {|{"skills":[{"name":"a","version":"1","files":[]}]}|};
      {|{"skills":[]}|}; {|{}|}; {|{"skills":{}}|}; {|[]|}; {|{|};
      {|{"skills":[]} x|};
      {|{"skills":[{"name":"a","version":null,"files":[]}]}|};
      {|{"skills":[{"name":"a","version":1,"files":[]}]}|};
      {|{"skills":[{"name":"a"}]}|}; {|{"skills":[{"files":[]}]}|};
      {|{"skills":[{"name":"a","files":[1]}]}|}; {|{"skills":["a"]}|};
      {|{"skills":[{"name":"a","files":[],"x":1}],"y":2}|};
      {|{"skills":[{"name":"first","name":"second","files":[]}]}|};
      {|{"skills":[],"skills":[{"name":"a","files":[]}]}|};
      {|{"skills":[{"name":"a","version":"1","version":2,"files":[]}]}|};
      {|{"skills":[{"name":"","files":[]}]}|};
      "{/*c*/\"skills\":[]}";
      {|{"skills":[{"name":"é","files":["é.md"]}]}|};
      {|{"skills":[{"name":"a","version":"","files":["SKILL.md","SKILL.md"]}]}|};
      {|{"skills":null}|}; {|{"skills":[null]}|};
      {|{"skills":[{"name":"a","version":true,"files":[]}]}|};
      {|{"skills":[{"name":"a","files":"SKILL.md"}]}|};
      {|{"skills":[{"name":"a","files":[null]}]}|};
      {|{"skills":[{"name":"\u0061","files":["SKILL.md"]}]}|};
      {|{"skills":[{"name":"a","files":[]},{"name":"b","version":"2","files":["b.md"]}]}|};
      ""; "null"; {|{"skills":[{"name":"a","files":[],}]}|} ];
  (* exit_code / split_head *)
  List.iteri
    (fun i status ->
      s30_p ("exit" ^ string_of_int i) (string_of_int (Http_engine.exit_code status)))
    [ Unix.WEXITED 0; Unix.WEXITED 3; Unix.WSIGNALED 9; Unix.WSTOPPED 19;
      Unix.WEXITED 255 ];
  let show_head i raw =
    s30_p ("head" ^ string_of_int i)
      (s30_exn (fun () ->
           match Http_engine.split_head raw with
           | None -> "<none>"
           | Some (code, headers, body) ->
               string_of_int code ^ "|"
               ^ String.concat ","
                   (List.map (fun (k, v) -> k ^ ":" ^ v) headers)
               ^ "|" ^ body))
  in
  List.iteri show_head
    [ "HTTP/1.1 200 OK\r\nContent-Type: Text\r\nX-A:  1 \r\n\r\nBODY";
      "HTTP/1.1 404 NF\n\nnf"; "garbage"; "";
      "HTTP/1.1 100 Continue\r\n\r\nHTTP/1.1 404 NF\n\nnf";
      "HTTP/1.1 200 Connection established\r\n\r\nHTTP/1.1 201 C\r\n\r\nmade";
      "HTTP/1.1 201 Connection established\r\n\r\nrest";
      "HTTP/1.1 100 Continue\r\n\r\nHTTP/1.1 200 OK\r\nX-A: 1\r\n\r\n"
      ^ String.make 100 'B';
      "HTTP/1.1 abc X\r\n\r\nB"; "HTTP/1.1 +200 X\r\n\r\nB";
      "HTTP/1.1 0xc8 X\r\n\r\nB"; "HTTP/1.1 2_00 X\r\n\r\nB";
      "HTTP/1.1 200_ X\r\n\r\nB"; "HTTP/1.1 _200 X\r\n\r\nB";
      "HTTP/1.1 0x_c8 X\r\n\r\nB"; "HTTP/1.1 0o310 X\r\n\r\nB";
      "HTTP/1.1 0x7fffffffffffffff X\r\n\r\nB";
      "HTTP/1.1 4611686018427387904 X\r\n\r\nB";
      "HTTP/1.1  200 X\r\n\r\nB"; "HTTP/1.1\t200 X\r\n\r\nB";
      "HTTP/1.1 200\r\nNoColon\r\nA:B:C\r\n: v\r\n\r\nB";
      "\r\n\r\nB"; "HTTP/1.1 200 OK\nX: y\r\n\r\nB";
      "HTTP/1.1 200 OK\r\n\r\n\r\nB"; "HTTP/1.1 199 Early\r\n\r\n"
      ^ String.make 80 'E';
      "HTTP/1.1 200 CONNECTION ESTABLISHED\r\n\r\n"
      ^ String.make 80 'C' ];
  (* fetch_ok *)
  let fetch_ok_case label script =
    s30_fetch_queue := script;
    s30_fetch_calls := [];
    let result =
      s30_exn (fun () ->
          match S30.fetch_ok s30_fetch ~url:"u" ~headers:[ ("A", "b") ] with
          | None -> "<none>"
          | Some body -> body)
    in
    s30_p label
      (result ^ ";calls=" ^ string_of_int (List.length !s30_fetch_calls))
  in
  fetch_ok_case "fok.retry"
    [ S30Resp (500, "e"); S30Resp (404, "e"); S30Resp (200, "ok") ];
  fetch_ok_case "fok.exhaust" [ S30None; S30None; S30None; S30Resp (200, "late") ];
  fetch_ok_case "fok.199" [ S30Resp (199, "b"); S30Resp (200, "ok") ];
  fetch_ok_case "fok.300" [ S30Resp (300, "b") ];
  fetch_ok_case "fok.299" [ S30Resp (299, "b") ];
  fetch_ok_case "fok.raise" [ S30Resp (500, "e"); S30Raise "boom" ];
  fetch_ok_case "fok.empty-body" [ S30Resp (204, "") ];
  (* http_fetch *)
  let http_case label result =
    Http_engine.script := [ result ];
    Http_engine.calls := [];
    let out =
      s30_exn (fun () ->
          match S30.http_fetch ~url:"https://h/x y" ~headers:[ ("A", "b") ] with
          | None -> "<none>"
          | Some (status, body) -> string_of_int status ^ ":" ^ body)
    in
    s30_p label (out ^ ";call=" ^ String.concat ";" !Http_engine.calls)
  in
  http_case "http.ok"
    (Ok { Http_engine.raw = "HTTP/1.1 200 OK\r\n\r\nBODY";
          status = Unix.WEXITED 0 });
  http_case "http.exit3"
    (Ok { Http_engine.raw = "HTTP/1.1 200 OK\r\n\r\nBODY";
          status = Unix.WEXITED 3 });
  http_case "http.signal"
    (Ok { Http_engine.raw = "HTTP/1.1 200 OK\r\n\r\nBODY";
          status = Unix.WSIGNALED 9 });
  http_case "http.error" (Error "spawn failed");
  http_case "http.100crash"
    (Ok { Http_engine.raw =
            "HTTP/1.1 100 Continue\r\n\r\nHTTP/1.1 404 NF\n\nnf";
          status = Unix.WEXITED 0 });
  (* FS helpers *)
  s30_reset ();
  s30_pb "fs.exists-missing" (S30.exists (s30_root ^ "/nope"));
  s30_write (s30_root ^ "/a/b.txt") "hello";
  s30_pb "fs.exists-file" (S30.exists (s30_root ^ "/a/b.txt"));
  s30_pb "fs.exists-dir" (S30.exists (s30_root ^ "/a"));
  s30_pb "fs.exists-under-file" (S30.exists (s30_root ^ "/a/b.txt/sub"));
  s30_po "fs.read-ok" (S30.read_file_opt (s30_root ^ "/a/b.txt"));
  s30_po "fs.read-missing" (S30.read_file_opt (s30_root ^ "/nope"));
  s30_po "fs.read-dir" (S30.read_file_opt (s30_root ^ "/a"));
  S30.write_file (s30_root ^ "/x/y/z.txt") "deep";
  s30_po "fs.write-deep" (S30.read_file_opt (s30_root ^ "/x/y/z.txt"));
  S30.write_file (s30_root ^ "/x/y/z.txt") "over";
  s30_po "fs.write-over" (S30.read_file_opt (s30_root ^ "/x/y/z.txt"));
  s30_p "fs.write-under-file"
    (s30_exn (fun () ->
         S30.write_file (s30_root ^ "/a/b.txt/sub") "x";
         "ok"));
  s30_p "fs.write-onto-dir"
    (s30_exn (fun () -> S30.write_file (s30_root ^ "/a") "x"; "ok"));
  Unix.symlink (s30_root ^ "/a/b.txt") (s30_root ^ "/link.txt");
  Unix.symlink (s30_root ^ "/a") (s30_root ^ "/linkdir");
  s30_po "fs.read-link" (S30.read_file_opt (s30_root ^ "/link.txt"));
  S30.remove_tree (s30_root ^ "/link.txt");
  s30_pb "fs.remove-linkfile-target" (S30.exists (s30_root ^ "/a/b.txt"));
  S30.remove_tree (s30_root ^ "/linkdir");
  s30_pb "fs.remove-linkdir-target" (S30.exists (s30_root ^ "/a/b.txt"));
  S30.remove_tree (s30_root ^ "/missing");
  S30.remove_tree (s30_root ^ "/x");
  s30_pb "fs.remove-tree" (S30.exists (s30_root ^ "/x"));
  S30.remove_tree (s30_root ^ "/a/b.txt");
  s30_p "fs.tree" (s30_tree ());
  (* log_error *)
  s30_reset ();
  S30.log_error "first";
  S30.log_error "second \x00bin";
  s30_p "log.basic" (s30_log () ^ ";tree=" ^ s30_tree ());
  s30_reset ();
  s30_write (s30_root ^ "/home/.local/share/opencode/log") "blocker";
  S30.log_error "swallowed";
  s30_p "log.blocked" (s30_log () ^ ";tree=" ^ s30_tree ());
  (* download direct *)
  s30_reset ();
  let download_case label dest script =
    s30_fetch_queue := script;
    s30_fetch_calls := [];
    let result =
      s30_exn (fun () ->
          string_of_bool
            (S30.download s30_fetch ~url:"https://h/f" ~destination:dest))
    in
    s30_p label (result ^ s30_state ())
  in
  download_case "dl.ok" (s30_root ^ "/d/f.txt") [ S30Resp (200, "DATA") ];
  download_case "dl.exists" (s30_root ^ "/d/f.txt") [];
  Global_paths.mkdir_p (s30_root ^ "/d/adir");
  download_case "dl.dest-dir" (s30_root ^ "/d/adir") [];
  download_case "dl.fetch-fail" (s30_root ^ "/d/g.txt")
    [ S30None; S30None; S30None ];
  s30_write (s30_root ^ "/d/blocker") "x";
  download_case "dl.write-fail" (s30_root ^ "/d/blocker/f.txt")
    [ S30Resp (200, "DATA") ];
  download_case "dl.raise" (s30_root ^ "/d/h.txt") [ S30Raise "boom" ];
  (* pull scenarios *)
  let base = "https://Example.com/skills" in
  let idx skills = S30Resp (200, "{\"skills\":[" ^ skills ^ "]}") in
  let cache = s30_root ^ "/cache" in
  s30_reset ();
  s30_pull "pull.basic" cache base
    [ idx {|{"name":"foo","files":["SKILL.md","ref/a.txt"]}|};
      S30Resp (200, "FOO"); S30Resp (200, "A") ];
  s30_reset ();
  s30_pull "pull.trailing" cache (base ^ "/")
    [ idx {|{"name":"foo","files":["foo.md"]}|}; S30Resp (200, "FOO") ];
  s30_reset ();
  s30_pull "pull.index-fail" cache base
    [ S30Resp (500, "e"); S30Resp (500, "e"); S30Resp (500, "e") ];
  s30_reset ();
  s30_pull "pull.index-bad" cache base [ S30Resp (200, "nope") ];
  s30_reset ();
  s30_pull "pull.index-raise" cache base [ S30Raise "boom" ];
  s30_reset ();
  s30_pull "pull.bad-origin" cache "notaurl" [];
  s30_reset ();
  s30_pull "pull.empty-url" cache "" [];
  s30_reset ();
  s30_pull "pull.scheme-only" cache "https://" [];
  s30_reset ();
  s30_pull "pull.unsafe-name" cache base
    [ idx {|{"name":"../evil","files":["SKILL.md"]}|} ];
  s30_reset ();
  s30_pull "pull.dot-name" cache base
    [ idx {|{"name":"..","files":["SKILL.md"]}|} ];
  s30_reset ();
  s30_pull "pull.no-manifest" cache base
    [ idx {|{"name":"foo","files":["a.txt"]}|} ];
  s30_reset ();
  s30_pull "pull.sub-manifest" cache base
    [ idx {|{"name":"foo","files":["sub/SKILL.md"]}|} ];
  s30_reset ();
  s30_pull "pull.unsafe-file" cache base
    [ idx {|{"name":"foo","files":["SKILL.md","../evil"]}|} ];
  s30_reset ();
  s30_pull "pull.abs-file" cache base
    [ idx {|{"name":"foo","files":["SKILL.md","https://evil.com/x"]}|} ];
  s30_reset ();
  s30_pull "pull.pct-traversal" cache base
    [ idx {|{"name":"foo","files":["SKILL.md","%2e%2e/evil"]}|} ];
  s30_reset ();
  s30_pull "pull.pct-ok" cache base
    [ idx {|{"name":"foo","files":["SKILL.md","a%20b.txt"]}|};
      S30Resp (200, "FOO"); S30Resp (200, "SP") ];
  s30_reset ();
  s30_pull "pull.manifest-fail" cache base
    [ idx {|{"name":"foo","files":["SKILL.md","a.txt"]}|};
      S30Resp (404, "nf"); S30Resp (404, "nf"); S30Resp (404, "nf");
      S30Resp (200, "A") ];
  s30_reset ();
  s30_pull "pull.partial-fail" cache base
    [ idx {|{"name":"foo","files":["SKILL.md","a.txt"]}|};
      S30Resp (200, "FOO"); S30None; S30None; S30None ];
  s30_reset ();
  s30_pull "pull.name-space" cache base
    [ idx {|{"name":"my skill","files":["SKILL.md"]}|};
      S30Resp (200, "FOO") ];
  s30_reset ();
  s30_pull "pull.name-at" cache base
    [ idx {|{"name":"a@b","files":["a@b.md"]}|}; S30Resp (200, "FOO") ];
  s30_reset ();
  s30_pull "pull.dup-files" cache base
    [ idx {|{"name":"foo","files":["SKILL.md","SKILL.md"]}|};
      S30Resp (200, "FOO") ];
  s30_reset ();
  s30_pull "pull.two-skills" cache base
    [ idx ({|{"name":"foo","files":["SKILL.md"]},|}
           ^ {|{"name":"bar","files":["bar.md"]}|});
      S30Resp (200, "FOO"); S30Resp (200, "BAR") ];
  s30_reset ();
  s30_pull "pull.empty-index" cache base [ idx "" ];
  s30_reset ();
  s30_pull "pull.query-base" cache "https://h/s?x=1"
    [ idx {|{"name":"foo","files":["SKILL.md"]}|}; S30Resp (200, "FOO") ];
  s30_reset ();
  s30_pull "pull.userinfo-base" cache "https://user@h:8443/s"
    [ idx {|{"name":"foo","files":["SKILL.md"]}|}; S30Resp (200, "FOO") ];
  (* in-place fill: existing kept, stale kept, missing filled *)
  s30_reset ();
  let root = s30_src cache (base ^ "/") ^ "/foo" in
  s30_write (root ^ "/SKILL.md") "OLD";
  s30_write (root ^ "/stale.txt") "STALE";
  s30_pull "pull.fill" cache base
    [ idx {|{"name":"foo","files":["SKILL.md","a.txt"]}|};
      S30Resp (200, "A") ];
  (* manifest is a directory: counts as present *)
  s30_reset ();
  Global_paths.mkdir_p (root ^ "/SKILL.md");
  s30_pull "pull.manifest-dir" cache base
    [ idx {|{"name":"foo","files":["SKILL.md"]}|} ];
  (* write failure in place: parent component is a file *)
  s30_reset ();
  s30_write (root ^ "/ref") "blocker";
  s30_pull "pull.write-fail" cache base
    [ idx {|{"name":"foo","files":["SKILL.md","ref/a.txt"]}|};
      S30Resp (200, "FOO"); S30Resp (200, "A") ];
  (* fetch raise in place: propagates, partial stays *)
  s30_reset ();
  s30_pull "pull.raise-inplace" cache base
    [ idx {|{"name":"foo","files":["SKILL.md","a.txt"]}|};
      S30Resp (200, "FOO"); S30Raise "boom" ];
  (* relative cache path *)
  s30_reset ();
  Global_paths.mkdir_p (s30_root ^ "/work");
  Unix.chdir (s30_root ^ "/work");
  s30_pull "pull.relative-cache" "relcache" base
    [ idx {|{"name":"foo","files":["SKILL.md"]}|}; S30Resp (200, "FOO") ];
  (* versioned sequence *)
  s30_reset ();
  let vidx version =
    idx ("{\"name\":\"foo\",\"version\":\"" ^ version
         ^ "\",\"files\":[\"SKILL.md\",\"a.txt\"]}")
  in
  s30_pull "ver.first" cache base
    [ vidx "1"; S30Resp (200, "V1"); S30Resp (200, "A1") ];
  Unix.unlink (root ^ "/a.txt");
  s30_write (root ^ "/stale.txt") "STALE";
  s30_pull "ver.same" cache base [ vidx "1"; S30Resp (200, "A1NEW") ];
  s30_pull "ver.change" cache base
    [ vidx "2"; S30Resp (200, "V2"); S30Resp (200, "A2") ];
  s30_pull "ver.change-fail" cache base
    [ vidx "3"; S30Resp (200, "V3"); S30None; S30None; S30None ];
  s30_pull "ver.change-ok" cache base
    [ vidx "3"; S30Resp (200, "V3"); S30Resp (200, "A3") ];
  s30_pull "ver.dropped" cache base
    [ idx {|{"name":"foo","files":["SKILL.md","a.txt","b.txt"]}|};
      S30Resp (200, "B") ];
  s30_pull "ver.newline-mismatch" cache base
    [ vidx "3\\n"; S30Resp (200, "V3n"); S30Resp (200, "A3n") ];
  (* version present, no cache at all, download fails *)
  s30_reset ();
  s30_pull "ver.fresh-fail" cache base
    [ vidx "1"; S30Resp (200, "V1"); S30None; S30None; S30None ];
  (* version change where root is a file *)
  s30_reset ();
  s30_write root "iamfile";
  s30_pull "ver.root-file" cache base
    [ vidx "1"; S30Resp (200, "V1"); S30Resp (200, "A1") ];
  (* version change, staging write failure keeps old *)
  s30_reset ();
  s30_pull "ver.setup" cache base
    [ vidx "1"; S30Resp (200, "V1"); S30Resp (200, "A1") ];
  s30_pull "ver.staging-write-fail" cache base
    [ idx {|{"name":"foo","version":"2","files":["SKILL.md","ref","ref/a.txt"]}|};
      S30Resp (200, "V2"); S30Resp (200, "REF"); S30Resp (200, "A2") ];
  (* fetch raise during refresh: Failure propagates, staging
     left behind; Sys_error is caught and logged *)
  s30_reset ();
  s30_pull "ver.setup2" cache base
    [ vidx "1"; S30Resp (200, "V1"); S30Resp (200, "A1") ];
  s30_pull "ver.raise-failure" cache base
    [ vidx "2"; S30Resp (200, "V2"); S30Raise "boom" ];
  s30_reset ();
  s30_pull "ver.setup3" cache base
    [ vidx "1"; S30Resp (200, "V1"); S30Resp (200, "A1") ];
  s30_pull "ver.raise-sys" cache base
    [ vidx "2"; S30Resp (200, "V2"); S30RaiseSys "disk gone" ];
  (* default fetch + explicit cache; explicit fetch + default cache *)
  s30_reset ();
  Http_engine.script :=
    [ Ok { Http_engine.raw =
             "HTTP/1.1 200 OK\r\n\r\n{\"skills\":[{\"name\":\"foo\",\"files\":[\"SKILL.md\"]}]}";
           status = Unix.WEXITED 0 };
      Ok { Http_engine.raw = "HTTP/1.1 200 OK\r\n\r\nFOO";
           status = Unix.WEXITED 0 } ];
  Http_engine.calls := [];
  s30_fetch_calls := [];
  let result =
    s30_exn (fun () -> "dirs=" ^ s30_dirs (S30.pull ~cache base))
  in
  s30_p "pull.default-fetch" (result ^ s30_state ());
  s30_reset ();
  s30_fetch_queue :=
    [ idx {|{"name":"foo","files":["SKILL.md"]}|}; S30Resp (200, "FOO") ];
  s30_fetch_calls := [];
  Http_engine.calls := [];
  let result =
    s30_exn (fun () -> "dirs=" ^ s30_dirs (S30.pull ~fetch:s30_fetch base))
  in
  s30_p "pull.default-cache" (result ^ s30_state ());
  (* pull_memoized *)
  s30_reset ();
  Http_engine.script :=
    [ Ok { Http_engine.raw =
             "HTTP/1.1 200 OK\r\n\r\n{\"skills\":[{\"name\":\"memo\",\"files\":[\"SKILL.md\"]}]}";
           status = Unix.WEXITED 0 };
      Ok { Http_engine.raw = "HTTP/1.1 200 OK\r\n\r\nMEMO";
           status = Unix.WEXITED 0 } ];
  Http_engine.calls := [];
  s30_fetch_calls := [];
  let memo label url =
    let result =
      s30_exn (fun () -> "dirs=" ^ s30_dirs (S30.pull_memoized url))
    in
    s30_p label (result ^ s30_state ())
  in
  memo "memo.first" "https://memo.example/s";
  memo "memo.second" "https://memo.example/s";
  memo "memo.slash-variant" "https://memo.example/s/";
  (* empty result not memoized *)
  Http_engine.script :=
    [ Error "x"; Error "x"; Error "x";
      Ok { Http_engine.raw = "HTTP/1.1 200 OK\r\n\r\n{\"skills\":[]}";
           status = Unix.WEXITED 0 } ];
  memo "memo.empty1" "https://empty.example/s";
  memo "memo.empty2" "https://empty.example/s";
  (* raising pull not memoized *)
  Http_engine.script :=
    [ Ok { Http_engine.raw =
             "HTTP/1.1 100 Continue\r\n\r\nHTTP/1.1 200 OK\r\n\r\n{}";
           status = Unix.WEXITED 0 };
      Ok { Http_engine.raw =
             "HTTP/1.1 200 OK\r\n\r\n{\"skills\":[{\"name\":\"memo\",\"files\":[\"SKILL.md\"]}]}";
           status = Unix.WEXITED 0 } ];
  memo "memo.raise" "https://raise.example/s";
  memo "memo.after-raise" "https://raise.example/s";
  memo "memo.cached" "https://raise.example/s"

(* Slice 30 differential driver (oracle side): openapi
   (402 lines). Scenario-for-scenario mirror of
   slice30_openapi_rattle.inc (probe scenarios from
   probe_openapi.ml plus extras). Prints hex so non-UTF8
   bytes are exact. Compile beside verbatim copies of
   cat-sla lib/json.ml, lib/openapi.ml, lib/which_util.ml,
   lib/global_paths.ml, the provider_bedrock sha256 extract
   (lines 47-176) and the fake openapi_snapshot /
   web_shell_snapshot stubs in this directory:
   ocamlc -w -a -thread -I +unix -o oracle30_openapi
     unix.cma threads.cma json.ml provider_bedrock.ml
     which_util.ml global_paths.ml openapi_snapshot.ml
     web_shell_snapshot.ml openapi.ml oracle_main30_openapi.ml
   where oracle_main30_openapi.ml is this file plus
   let () = slice30_openapi_run (). *)
module O = Openapi

let s30_hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b

let s30_p l s = Printf.printf "%s %s\n" l (s30_hex s)
let s30_pj l j = s30_p l (Json.to_string j)
let s30_pb l b = Printf.printf "%s %b\n" l b
let s30_po l = function None -> s30_p l "<none>" | Some s -> s30_p l s
let s30_j s = Json.parse_exn s
let s30_try_pj l f = try s30_pj l (f ()) with Failure m -> s30_p l ("FAIL:" ^ m)
let s30_try_p l f = try s30_p l (f ()) with Failure m -> s30_p l ("FAIL:" ^ m)

let s30_gz_hello =
  "\x1f\x8b\x08\x00\x00\x00\x00\x00\x02\x03\xcb\x48\xcd\xc9\xc9\x57\x48\xaf\xca\x2c\xe0\x02\x00\x39\x7c\x63\x56\x0b\x00\x00\x00"

let s30_gz_empty =
  "\x1f\x8b\x08\x00\x00\x00\x00\x00\x02\x03\x03\x00\x00\x00\x00\x00\x00\x00\x00\x00"

let slice30_openapi_run () =
  s30_p "prefix" O.prefix;
  s30_pj "rm1" (Json.Object (O.remove_field "a"
    (match s30_j {|{"a":1,"b":2}|} with Json.Object f -> f | _ -> [])));
  s30_pj "rm2" (Json.Object (O.remove_field "x"
    (match s30_j {|{"a":1}|} with Json.Object f -> f | _ -> [])));
  s30_pj "rm3" (Json.Object (O.remove_field "" []));
  s30_pj "rm-dup" (Json.Object (O.remove_field "a"
    [ ("a", Json.Number "1"); ("b", Json.Number "2"); ("a", Json.Number "3") ]));
  List.iteri (fun i s -> s30_pb (Printf.sprintf "isdesc%d" i) (O.is_description (s30_j s));
     s30_po (Printf.sprintf "desc%d" i) (O.description_of (s30_j s)))
    [ {|{"description":"x"}|}; {|{"description":""}|}; {|{"description":1}|}; {|{"description":"x","a":1}|}; {|{"a":1,"description":"x"}|}; {|{}|}; {|"description"|}; {|[{"description":"x"}]|}; {|{"description":null}|}; {|{"description":true}|}; {|{"Description":"x"}|} ];
  let s30_dup_desc =
    Json.Object [ ("description", Json.String "a"); ("description", Json.String "b") ] in
  s30_pb "isdesc-dup" (O.is_description s30_dup_desc);
  s30_po "desc-dup" (O.description_of s30_dup_desc);
  List.iteri (fun i s -> s30_pj (Printf.sprintf "lift%d" i) (O.lift_parameter (s30_j s)))
    [ {|{"name":"p","schema":{"type":"string","description":"D"}}|}; {|{"name":"p","description":"keep","schema":{"description":"D"}}|}; {|{"name":"p","description":null,"schema":{"description":"D"}}|}; {|{"name":"p","description":0,"schema":{"description":"D"}}|}; {|{"name":"p"}|}; {|{"name":"p","schema":"str"}|}; {|{"name":"p","schema":null}|}; {|{"name":"p","schema":{"type":"string"}}|}; {|{"name":"p","schema":{"description":42}}|}; {|{"name":"p","schema":{"description":""}}|}; {|{"schema":{"allOf":[{"description":"A"},{"type":"string"}],"description":"S"}}|}; {|{"schema":{"allOf":[{"type":"string"},{"description":"A"},{"description":"B"}]}}|}; {|{"schema":{"allOf":[{"description":"A"}]}}|}; {|{"schema":{"allOf":[{"description":"A"},{"type":"string"}]}}|}; {|{"schema":{"type":"object","allOf":[{"description":"A"},{"type":"string"}]}}|}; {|{"schema":{"type":"object","allOf":[{"description":"A"},{"type":"string"},{"type":"number"}]}}|}; {|{"schema":{"allOf":[{"description":"A"},{"type":"string"},{"type":"number"}]}}|}; {|{"schema":{"allOf":"nope","description":"S"}}|}; {|{"schema":{"allOf":[{"description":1},{"type":"string"}],"description":"S"}}|}; {|{"schema":{"allOf":[{"description":"A","x":1}],"description":"S"}}|}; {|{"schema":{"allOf":[],"description":"S"}}|}; {|{"schema":{"allOf":[{"description":"A"},"str"]}}|}; {|{"schema":{"allOf":[{"description":"A"},null]}}|}; {|{"schema":{"allOf":[{"description":"A"},[{"description":"inner"}]]}}|}; {|"param"|}; {|42|}; {|null|}; {|[{"schema":{"description":"D"}}]|}; {|{"z":1,"schema":{"description":"D"},"a":2}|}; {|{"schema":{"description":42,"allOf":[{"description":"A"}]}}|}; {|{"schema":{"allOf":[{"description":"A"},{"description":"B"},{"type":"string"}]}}|}; {|{"schema":[]}|}; {|{"description":"x","schema":{"allOf":[{"description":"A"}]}}|} ];
  s30_pj "lift-dup-schema" (O.lift_parameter (Json.Object
    [ ("schema", Json.Object [ ("description", Json.String "D"); ("type", Json.String "s") ]);
      ("schema", Json.Object [ ("description", Json.String "E") ]) ]));
  s30_pj "lift-dup-schema2" (O.lift_parameter (Json.Object
    [ ("schema", Json.String "first");
      ("schema", Json.Object [ ("description", Json.String "E") ]) ]));
  s30_pj "lift-dup-in-schema" (O.lift_parameter (Json.Object
    [ ("schema", Json.Object
        [ ("description", Json.String "first");
          ("description", Json.String "second");
          ("allOf", Json.Array [ Json.Object [ ("description", Json.String "A1") ] ]);
          ("allOf", Json.Array [ Json.Object [ ("description", Json.String "A2") ] ]) ]) ]));
  List.iteri (fun i s -> s30_pj (Printf.sprintf "lifts%d" i) (O.lift_parameter_descriptions (s30_j s)))
    [ {|{"paths":{"/a":{"get":{"parameters":[{"schema":{"description":"D"}}],"x":1},"post":{"parameters":[]}}}}|}; {|{"paths":{"/a":{"get":{"parameters":"no"}}}}|}; {|{"paths":{"/a":{"get":{}}}}|}; {|{"paths":{"/a":"item"}}|}; {|{"paths":{"/a":{"get":"op"}}}|}; {|{"paths":"no"}|}; {|{"other":1}|}; {|"doc"|}; {|{"paths":{}}|}; {|{"z":0,"paths":{"/a":{"get":{"parameters":[{"name":"p","schema":{"allOf":[{"description":"A"},{"$ref":"#/components/schemas/Foo"}]}}]}}},"a":1}|}; {|{"paths":{"/a":{"get":{"parameters":[1,"x",null]}}}}|} ];
  s30_pj "lifts-dup-paths" (O.lift_parameter_descriptions (Json.Object
    [ ("paths", Json.Object [ ("/a", Json.Object [ ("get", Json.Object
          [ ("parameters", Json.Array [ Json.Object
              [ ("schema", Json.Object [ ("description", Json.String "D") ]) ] ]) ]) ]) ]);
      ("paths", Json.Object []) ]));
  List.iteri (fun i (a, b) -> s30_pb (Printf.sprintf "sw%d" i) (O.starts_with a b))
    [ ({||}, {||}); ({||}, {|x|}); ({|ab|}, {|abc|}); ({|abc|}, {|ab|}); ({|AB|}, {|abc|}); ({|a|}, {|a|}) ];
  List.iteri (fun i s -> s30_po (Printf.sprintf "ref%d" i) (O.ref_name (s30_j s)))
    [ {|"#/components/schemas/Foo"|}; {|"#/components/schemas/"|}; {|"#/components/schemas"|}; {|"#/components/schemas/Foo/Bar"|}; {|"x#/components/schemas/Foo"|}; {|"#/Components/schemas/Foo"|}; {|42|}; {|null|}; {|""|}; {|"#/components/schemas/Foo "|} ];
  List.iteri (fun i s -> s30_pj (Printf.sprintf "ren%d" i) (O.rename_refs (fun n -> if n = "Foo" then "Bar" else n ^ "!") (s30_j s)))
    [ {|{"$ref":"#/components/schemas/Foo"}|}; {|{"$ref":"#/components/schemas/Other","x":{"$ref":"#/components/schemas/Foo"}}|}; {|[{"$ref":"#/components/schemas/Foo"},"#/components/schemas/Foo"]|}; {|{"$ref":42}|}; {|{"$ref":"#/other/Foo"}|}; {|{" $ref":"#/components/schemas/Foo","$ref ":"#/components/schemas/Foo"}|}; {|{"a":"#/components/schemas/Foo"}|}; {|"str"|}; {|42|}; {|{"$ref":"#/components/schemas/"}|} ];
  s30_pj "ren-dup" (O.rename_refs (fun n -> if n = "Foo" then "Bar" else n ^ "!")
    (Json.Object [ ("$ref", Json.String "#/components/schemas/Foo");
                   ("$ref", Json.String "#/components/schemas/Other") ]));
  s30_pj "ren-empty" (O.rename_refs (fun _ -> "") (s30_j {|{"$ref":"#/components/schemas/Foo"}|}));
  s30_pj "ren-id" (O.rename_refs (fun n -> n) (s30_j {|{"$ref":"#/components/schemas/Foo"}|}));
  List.iteri (fun i s -> s30_try_pj (Printf.sprintf "can%d" i) (fun () -> O.canonical [] [] (s30_j s)))
    [ {|{"b":1,"a":2,"A":3,"a0":4}|}; {|{"b":{"d":1,"c":2},"a":[{"y":1,"x":2}]}|}; {|{"$ref":"#/components/schemas/Foo"}|}; {|[]|}; {|{}|}; {|{"":1,"a":2}|}; {|{"z":1,"\u00e9":2,"a":3}|}; {|[{"b":1,"a":2},3,"x",null,true]|} ];
  s30_pj "can-dup" (O.canonical [] [] (Json.Object
    [ ("b", Json.Number "1"); ("a", Json.Number "2");
      ("b", Json.Number "3"); ("a", Json.Number "4") ]));
  let s30_inline = [ ("Foo", s30_j {|{"type":"string"}|});
                     ("Bar", s30_j {|{"$ref":"#/components/schemas/Foo","x":1}|}) ] in
  s30_try_pj "can-inline1" (fun () -> O.canonical s30_inline [] (s30_j {|{"$ref":"#/components/schemas/Foo"}|}));
  s30_try_pj "can-inline2" (fun () -> O.canonical s30_inline [] (s30_j {|{"$ref":"#/components/schemas/Bar"}|}));
  s30_try_pj "can-inline-sibling" (fun () -> O.canonical s30_inline []
    (s30_j {|{"a":{"$ref":"#/components/schemas/Foo"},"b":{"$ref":"#/components/schemas/Foo"}}|}));
  s30_try_pj "can-inline-otherkey" (fun () -> O.canonical s30_inline [] (s30_j {|{"x":"#/components/schemas/Foo"}|}));
  s30_try_pj "can-inline-missing" (fun () -> O.canonical s30_inline [] (s30_j {|{"$ref":"#/components/schemas/Nope"}|}));
  s30_try_pj "can-inline-self" (fun () -> O.canonical
    [ ("Foo", s30_j {|{"$ref":"#/components/schemas/Foo"}|}) ] []
    (s30_j {|{"$ref":"#/components/schemas/Foo"}|}));
  s30_try_pj "can-inline-mutual" (fun () -> O.canonical
    [ ("A", s30_j {|{"$ref":"#/components/schemas/B"}|});
      ("B", s30_j {|{"$ref":"#/components/schemas/A"}|}) ] []
    (s30_j {|{"$ref":"#/components/schemas/A"}|}));
  s30_try_pj "can-inline-otherkey-rec" (fun () -> O.canonical
    [ ("Foo", s30_j {|{"x":{"$ref":"#/components/schemas/Foo"}}|}) ] []
    (s30_j {|{"$ref":"#/components/schemas/Foo"}|}));
  s30_try_pj "can-inline-dup" (fun () -> O.canonical
    [ ("Foo", s30_j {|{"v":1}|}); ("Foo", s30_j {|{"v":2}|}) ] []
    (s30_j {|{"$ref":"#/components/schemas/Foo"}|}));
  s30_try_pj "can-seen" (fun () -> O.canonical s30_inline [ "Foo" ]
    (s30_j {|{"$ref":"#/components/schemas/Foo"}|}));
  s30_try_p "shape1" (fun () -> O.shape (s30_j {|{"b":1,"a":"x\ny"}|}));
  s30_try_p "shape-inline" (fun () -> O.shape ~inline:s30_inline (s30_j {|{"$ref":"#/components/schemas/Bar"}|}));
  s30_try_p "shape-num" (fun () -> O.shape (s30_j {|{"v":1.0}|}));
  List.iteri (fun i s ->
    s30_p (Printf.sprintf "ssd%d" i) (O.strip_suffix_digits s);
    s30_p (Printf.sprintf "sud%d" i) (O.strip_underscore_digits s);
    s30_po (Printf.sprintf "enc%d" i) (O.encoded_base s))
    [ {||}; {|123|}; {|a123|}; {|a1b2|}; {|a_1|}; {|Union_|}; {|Union_12|}; {|0|}; {|a_|}; {|a|}; {|_1|}; {|_|}; {|a_1_2|}; {|a__1|}; {|a_1b|}; {|a1|}; {|_123|}; {|a_0|}; {|FooEncoded_2|}; {|FooEncoded_|}; {|Encoded_2|}; {|Encoded|}; {|xEncoded_2x|}; {|Encoded_2_3|}; {|encoded_2|}; {|FooEncoded2|}; {|FooEncoded__2|}; {|_Encoded_1|}; {|a_b_|}; {|a_1_|}; {|__|}; {|FooEncoded_0|}; {|EncodedEncoded_9|} ];
  List.iteri (fun i s -> s30_pj (Printf.sprintf "schemas%d" i) (Json.Object (O.schemas_of (s30_j s)));
     s30_pj (Printf.sprintf "with%d" i) (O.with_schemas (s30_j s) [ ("New", s30_j {|{"type":"string"}|}) ]))
    [ {|{"components":{"schemas":{"Foo":{"type":"string"}},"other":1},"paths":{}}|}; {|{"components":{"other":1}}|}; {|{"components":"no"}|}; {|{"components":{"schemas":"no"}}|}; {|{}|}; {|"doc"|}; {|{"components":{"schemas":{}}}|}; {|{"components":{"schemas":{"B":{},"A":{}}}}|} ];
  let s30_dup_comp = Json.Object
    [ ("components", Json.Object [ ("schemas", Json.Object [ ("A", Json.Null) ]);
                                   ("schemas", Json.Object []) ]);
      ("components", Json.Object [ ("schemas", Json.Object [ ("B", Json.Null) ]) ]);
      ("components", Json.String "no") ] in
  s30_pj "schemas-dup" (Json.Object (O.schemas_of s30_dup_comp));
  s30_pj "with-dup" (O.with_schemas s30_dup_comp [ ("New", Json.Null) ]);
  List.iteri (fun i s -> s30_pj (Printf.sprintf "collapse%d" i) (O.collapse_copies (s30_j s)))
    [ {|{"components":{"schemas":{"Foo":{"type":"string"},"Foo_1":{"type":"string"}}},"paths":{"/a":{"get":{"responses":{"200":{"content":{"x":{"schema":{"$ref":"#/components/schemas/Foo_1"}}}}}}}}}|}; {|{"components":{"schemas":{"Foo":{"type":"string"},"Foo_1":{"type":"number"}}}}|}; {|{"components":{"schemas":{"Foo_1":{"type":"string"}}}}|}; {|{"components":{"schemas":{"Foo":{"type":"string"},"Foo_":{"type":"string"}}}}|}; {|{"components":{"schemas":{"Foo":{"type":"string"},"Foo_0":{"type":"string"},"Foo_01":{"type":"string"}}}}|}; {|{"components":{"schemas":{"Foo":{"b":1,"a":2},"Foo_1":{"a":2,"b":1}}}}|}; {|{"components":{"schemas":{"Foo":{"v":1},"Foo_1":{"v":1.0}}}}|}; {|{"components":{"schemas":{"Foo":{"$ref":"#/components/schemas/Foo_1"},"Foo_1":{"$ref":"#/components/schemas/Foo"}}}}|}; {|{"components":{"schemas":{"Foo":{"type":"string"},"Foo_1":{"type":"string"},"Foo_1_2":{"type":"string"}}}}|}; {|{"components":{"schemas":{"Foo":{"type":"string"},"Foo_1":{"type":"number"},"Foo_1_2":{"type":"number"}}}}|}; {|{"components":{"schemas":{"A":{"$ref":"#/components/schemas/B"},"A_1":{"$ref":"#/components/schemas/B_1"},"B":{"type":"string"},"B_1":{"type":"number"}}}}|}; {|{"components":{"schemas":{"A":{"$ref":"#/components/schemas/B"},"A_1":{"$ref":"#/components/schemas/B_1"},"B":{"type":"string"},"B_1":{"type":"string"}}}}|}; {|{}|}; {|{"components":{"schemas":"no"}}|}; {|{"components":{"schemas":{"Foo":{"type":"string"}}},"x":{"$ref":"#/components/schemas/Foo_9"}}|}; {|{"components":{"schemas":{"Foo_2":{"type":"string"},"Foo":{"type":"string"}}}}|}; {|{"components":{"schemas":{"A_1":{"type":"string"},"A":{"type":"string"},"B_1":{"type":"number"},"B":{"type":"string"}}}}|} ];
  s30_pj "collapse-dup" (O.collapse_copies (Json.Object
    [ ("components", Json.Object [ ("schemas", Json.Object
        [ ("Foo", Json.Object [ ("type", Json.String "string") ]);
          ("Foo_1", Json.Object [ ("type", Json.String "string") ]);
          ("Foo_1", Json.Object [ ("type", Json.String "number") ]) ]) ]) ]));
  List.iteri (fun i s -> s30_try_pj (Printf.sprintf "stab%d" i) (fun () -> O.stabilize (s30_j s)))
    [ {|{"components":{"schemas":{"Foo":{"type":"string"}}}}|}; {|{"components":{"schemas":{"Union_":{},"Union_1":{"type":"string"},"Union_2":{"type":"number"}}},"x":{"$ref":"#/components/schemas/Union_1"}}|}; {|{"components":{"schemas":{"Union_1":{"type":"string"}}}}|}; {|{"components":{"schemas":{"Objects_":{},"Objects_3":{"type":"string"},"Arrays_":{},"Arrays_2":{"type":"string"}}}}|}; {|{"components":{"schemas":{"Union_":{},"Union":{"type":"string"},"Union_1x":{"type":"string"}}}}|}; {|{"components":{"schemas":{"FooEncoded":{"type":"string"},"FooEncoded_2":{"type":"number"}}}}|}; {|{"components":{"schemas":{"FooEncoded_2":{"type":"number"}}}}|}; {|{"components":{"schemas":{"FooEncoded":{"type":"string"}}}}|}; {|{"components":{"schemas":{"Union_":{},"Union_1":{"type":"string"},"Union_2":{"type":"string"}}}}|}; {|{"components":{"schemas":{"Union_":{},"Union_1":{"$ref":"#/components/schemas/Union_2"},"Union_2":{"type":"string"}}}}|}; {|{"components":{"schemas":{"Union_":{},"Union_1":{"$ref":"#/components/schemas/Union_1"}}}}|}; {|{"components":{"schemas":{"Union_":{},"Union_1":{"$ref":"#/components/schemas/Union_2"},"Union_2":{"type":"string"},"Union_3":{"$ref":{"type":"string"}}}}}|}; {|{"components":{"schemas":{"Zed":{},"Alpha":{},"Foo":{"type":"string"},"Foo_1":{"type":"string"}}}}|}; {|{"components":{"schemas":"no"}}|}; {|{}|}; {|{"paths":{"/a":{"get":{"x":{"$ref":"#/components/schemas/Union_1"}}}}}|}; {|{"components":{"schemas":{"Union_":{},"Union_12":{"type":"string"}}}}|}; {|{"components":{"schemas":{"Union_":{},"BarEncoded_1":{"type":"string"},"BarEncoded":{"type":"number"}}}}|}; {|{"components":{"schemas":{"FooEncoded_1":{"type":"string"},"FooEncoded_2":{"type":"string"}}}}|}; {|{"components":{"schemas":{"Union_":{},"Union_1":{"$ref":"#/components/schemas/Foo"},"Foo":{"type":"string"}}}}|}; {|{"components":{"schemas":{"Union_":{},"Union_1":{"$ref":"#/components/schemas/Missing"}}}}|}; {|{"components":{"schemas":{"Arrays_":{},"Arrays_10":{"items":{"$ref":"#/components/schemas/Arrays_11"}},"Arrays_11":{"type":"string"}}}}|} ];
  s30_try_pj "stab-dup-anon" (fun () -> O.stabilize (Json.Object
    [ ("components", Json.Object [ ("schemas", Json.Object
        [ ("Union_", Json.Object []);
          ("Union_1", Json.Object [ ("type", Json.String "string") ]);
          ("Union_1", Json.Object [ ("type", Json.String "number") ]) ]) ]) ]));
  s30_try_pj "stab-dup-plain" (fun () -> O.stabilize (Json.Object
    [ ("components", Json.Object [ ("schemas", Json.Object
        [ ("Foo", Json.Object [ ("type", Json.String "string") ]);
          ("Foo", Json.Object [ ("type", Json.String "number") ]) ]) ]) ]));
  s30_try_pj "stab-dup-plain-eq" (fun () -> O.stabilize (Json.Object
    [ ("components", Json.Object [ ("schemas", Json.Object
        [ ("Foo", Json.Object [ ("type", Json.String "string") ]);
          ("Foo", Json.Object [ ("type", Json.String "string") ]) ]) ]) ]));
  List.iteri (fun i s -> s30_po (Printf.sprintf "b64-%d" i) (O.base64_decode s))
    [ {||}; {|QQ==|}; {|QUE=|}; {|QUFB|}; {|QQ|}; {|QQ=|}; {|QQ==QQ==|}; {|Q===|}; {|=QQ=|}; {|QQ=Q|}; {|QUFB====|}; {|Q Q=|}; {|-_==|}; {|QR==|}; {|Q/==|}; {|qq==|}; {|QUJDRA==|}; {|QUJDREVG|}; {|////|}; {|++++|}; {|0000|}; {|zzzz|}; {|QQ==QQ|}; {|====|}; {|A===|}; {|AB=C|}; {|ABC=|}; {|AB==CD==|}; {|QUJDRA|}; {|QUJDREY=|} ];
  s30_po "b64-nonutf8" (O.base64_decode "\xff\xff\xff\xff");
  s30_po "b64-newline" (O.base64_decode "QQ==\n");
  s30_po "gz-hello" (O.gunzip_text s30_gz_hello);
  s30_po "gz-empty-member" (O.gunzip_text s30_gz_empty);
  s30_po "gz-empty-input" (O.gunzip_text "");
  s30_po "gz-garbage" (O.gunzip_text "not gzip at all");
  s30_po "gz-truncated" (O.gunzip_text (String.sub s30_gz_hello 0 20));
  s30_po "gz-trailing" (O.gunzip_text (s30_gz_hello ^ "junk"));
  s30_po "gz-concat" (O.gunzip_text (s30_gz_hello ^ s30_gz_hello));
  s30_po "gz-concat-empty" (O.gunzip_text (s30_gz_empty ^ s30_gz_hello));
  (match O.document_text () with
   | None -> s30_p "doc" "<none>"
   | Some s -> Printf.printf "doc len=%d sum=%d first=%s last=%s\n"
       (String.length s)
       (String.fold_left (fun a c -> a + Char.code c) 0 s)
       (s30_hex (String.sub s 0 20))
       (s30_hex (String.sub s (String.length s - 20) 20)));
  (match O.document_text () with
   | None -> s30_p "doc2" "<none>"
   | Some s -> Printf.printf "doc2 len=%d\n" (String.length s));
  (match O.web_shell_text () with
   | None -> s30_p "web" "<none>"
   | Some s -> Printf.printf "web len=%d sum=%d first=%s last=%s\n"
       (String.length s)
       (String.fold_left (fun a c -> a + Char.code c) 0 s)
       (s30_hex (String.sub s 0 12))
       (s30_hex (String.sub s (String.length s - 12) 12)));
  (match O.web_shell_text () with
   | None -> s30_p "web2" "<none>"
   | Some s -> Printf.printf "web2 len=%d\n" (String.length s))

(* Slice 30 differential driver (oracle side): qr
   (416 lines, no dependencies). Scenario-for-scenario
   mirror of slice30_qr_rattle.inc, generated by
   gen_inc.py from one case table. Matrices print as
   size/dark/FNV-1a-64 hash plus full rows for selected
   cases; bytes print hex; raises print the
   Invalid_argument payload (or Division_by_zero) hex.
   Compile beside a verbatim copy of cat-sla lib/qr.ml:
   ocamlc -w -a -thread -I +unix -o oracle30_qr
     unix.cma threads.cma qr.ml oracle_main30_qr.ml
   where oracle_main30_qr.ml is this file plus
   let () = slice30_qr_run (). *)
module Q = Qr

let s30_hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b

let s30_p l s = Printf.printf "%s %s\n" l s
let s30_pi l i = Printf.printf "%s %d\n" l i
let s30_pb l b = Printf.printf "%s %b\n" l b

let s30_try l f =
  Printf.printf "%s %s\n" l
    (try "ok " ^ f ()
     with
     | Invalid_argument m -> "err " ^ s30_hex m
     | Division_by_zero -> "err " ^ s30_hex "Division_by_zero")

let s30_ints l = "[" ^ String.concat "," (List.map string_of_int l) ^ "]"
let s30_rep b n = String.make n (Char.chr b)
let s30_pat n seed =
  String.init n (fun i -> Char.chr ((i * 31 + seed) land 255))

let s30_hash m =
  let h = ref 0xcbf29ce484222325L in
  let mix x =
    h := Int64.mul (Int64.logxor !h (Int64.of_int x)) 0x100000001b3L
  in
  mix (Array.length m);
  Array.iter
    (fun row ->
      mix (Array.length row);
      Array.iter (fun c -> mix (if c then 1 else 0)) row)
    m;
  Printf.sprintf "%016Lx" !h

let s30_dark m =
  Array.fold_left
    (fun a row -> Array.fold_left (fun a c -> a + if c then 1 else 0) a row)
    0 m

let s30_matrix_str m =
  Printf.sprintf "size=%d dark=%d hash=%s" (Array.length m) (s30_dark m)
    (s30_hash m)

let s30_row_str row =
  String.concat "" (List.map (fun c -> if c then "1" else "0") (Array.to_list row))

let s30_rows l m =
  Array.iteri (fun y row -> Printf.printf "%s.r%d %s\n" l y (s30_row_str row)) m

let s30_rows_str m =
  String.concat "/" (Array.to_list (Array.map s30_row_str m))

let s30_bytes_str s =
  Printf.sprintf "len=%d hex=%s" (String.length s) (s30_hex s)

let s30_parse_row s = Array.init (String.length s) (fun i -> s.[i] = '1')
let s30_parse rows = Array.of_list (List.map s30_parse_row rows)

let s30_mask_grid mask =
  let rows =
    List.init 6 (fun y ->
        String.concat ""
          (List.init 6 (fun x -> if mask x y then "1" else "0")))
  in
  String.concat "/" rows
  ^ " neg="
  ^ String.concat ""
      (List.map
         (fun (x, y) -> if mask x y then "1" else "0")
         [ (-1, 0); (0, -1); (-3, -2); (100, 100) ])

let s30_format_grid mask size =
  let g = Array.make_matrix size size false in
  Q.draw_format mask size (fun x y d -> g.(y).(x) <- d);
  g

let s30_format l mask size =
  s30_try l (fun () -> s30_matrix_str (s30_format_grid mask size))

let s30_format_calls l mask size =
  let calls = ref [] in
  Q.draw_format mask size (fun x y d -> calls := (x, y, d) :: !calls);
  s30_p l
    (String.concat ";"
       (List.map
          (fun (x, y, d) -> Printf.sprintf "%d,%d,%d" x y (if d then 1 else 0))
          (List.rev !calls)))

let s30_funcpat_gen v size =
  let g = Array.make_matrix (max size 0) (max size 0) false in
  let r = Array.make_matrix (max size 0) (max size 0) false in
  let oob = ref 0 in
  let result =
    try
      Q.draw_function_patterns v size (fun x y d ->
          if x >= 0 && y >= 0 && x < size && y < size then begin
            g.(y).(x) <- d;
            r.(y).(x) <- true
          end
          else incr oob);
      "ok"
    with
    | Invalid_argument m -> "err " ^ s30_hex m
    | Division_by_zero -> "err " ^ s30_hex "Division_by_zero"
  in
  (result, g, r, !oob)

let s30_funcpat l v size =
  let result, g, r, oob = s30_funcpat_gen v size in
  Printf.printf "%s %s %s reserved=%d oob=%d\n" l result (s30_matrix_str g)
    (s30_dark r) oob

let s30_funcpat_rows l v size =
  let result, g, _r, _oob = s30_funcpat_gen v size in
  Printf.printf "%s %s %s\n" l result (s30_matrix_str g);
  s30_rows l g

let s30_drawcw l mrows rrows cw =
  let m = s30_parse mrows in
  let r = s30_parse rrows in
  let result =
    try
      Q.draw_codewords m r cw;
      "ok"
    with
    | Invalid_argument msg -> "err " ^ s30_hex msg
    | Division_by_zero -> "err " ^ s30_hex "Division_by_zero"
  in
  Printf.printf "%s %s rows=%s\n" l result (s30_rows_str m)

let s30_enc l text =
  s30_try l (fun () -> s30_matrix_str (Q.encode text))

let s30_enc_rows l text =
  s30_enc l text;
  s30_rows l (Q.encode text)

let slice30_qr_run () =
  s30_p "ecc" (s30_ints (Array.to_list Q.ecc_per_block));
  s30_p "blocks" (s30_ints (Array.to_list Q.blocks));
  s30_pi "raw-2" (Q.raw_modules (-2));
  s30_try "cap-2" (fun () -> string_of_int (Q.data_capacity (-2)));
  s30_pi "raw-1" (Q.raw_modules (-1));
  s30_try "cap-1" (fun () -> string_of_int (Q.data_capacity (-1)));
  s30_pi "raw0" (Q.raw_modules (0));
  s30_try "cap0" (fun () -> string_of_int (Q.data_capacity (0)));
  s30_pi "raw1" (Q.raw_modules (1));
  s30_try "cap1" (fun () -> string_of_int (Q.data_capacity (1)));
  s30_pi "raw2" (Q.raw_modules (2));
  s30_try "cap2" (fun () -> string_of_int (Q.data_capacity (2)));
  s30_pi "raw3" (Q.raw_modules (3));
  s30_try "cap3" (fun () -> string_of_int (Q.data_capacity (3)));
  s30_pi "raw4" (Q.raw_modules (4));
  s30_try "cap4" (fun () -> string_of_int (Q.data_capacity (4)));
  s30_pi "raw5" (Q.raw_modules (5));
  s30_try "cap5" (fun () -> string_of_int (Q.data_capacity (5)));
  s30_pi "raw6" (Q.raw_modules (6));
  s30_try "cap6" (fun () -> string_of_int (Q.data_capacity (6)));
  s30_pi "raw7" (Q.raw_modules (7));
  s30_try "cap7" (fun () -> string_of_int (Q.data_capacity (7)));
  s30_pi "raw8" (Q.raw_modules (8));
  s30_try "cap8" (fun () -> string_of_int (Q.data_capacity (8)));
  s30_pi "raw9" (Q.raw_modules (9));
  s30_try "cap9" (fun () -> string_of_int (Q.data_capacity (9)));
  s30_pi "raw10" (Q.raw_modules (10));
  s30_try "cap10" (fun () -> string_of_int (Q.data_capacity (10)));
  s30_pi "raw11" (Q.raw_modules (11));
  s30_try "cap11" (fun () -> string_of_int (Q.data_capacity (11)));
  s30_pi "raw12" (Q.raw_modules (12));
  s30_try "cap12" (fun () -> string_of_int (Q.data_capacity (12)));
  s30_pi "raw13" (Q.raw_modules (13));
  s30_try "cap13" (fun () -> string_of_int (Q.data_capacity (13)));
  s30_pi "raw14" (Q.raw_modules (14));
  s30_try "cap14" (fun () -> string_of_int (Q.data_capacity (14)));
  s30_pi "raw15" (Q.raw_modules (15));
  s30_try "cap15" (fun () -> string_of_int (Q.data_capacity (15)));
  s30_pi "raw16" (Q.raw_modules (16));
  s30_try "cap16" (fun () -> string_of_int (Q.data_capacity (16)));
  s30_pi "raw17" (Q.raw_modules (17));
  s30_try "cap17" (fun () -> string_of_int (Q.data_capacity (17)));
  s30_pi "raw18" (Q.raw_modules (18));
  s30_try "cap18" (fun () -> string_of_int (Q.data_capacity (18)));
  s30_pi "raw19" (Q.raw_modules (19));
  s30_try "cap19" (fun () -> string_of_int (Q.data_capacity (19)));
  s30_pi "raw20" (Q.raw_modules (20));
  s30_try "cap20" (fun () -> string_of_int (Q.data_capacity (20)));
  s30_pi "raw21" (Q.raw_modules (21));
  s30_try "cap21" (fun () -> string_of_int (Q.data_capacity (21)));
  s30_pi "raw22" (Q.raw_modules (22));
  s30_try "cap22" (fun () -> string_of_int (Q.data_capacity (22)));
  s30_pi "raw23" (Q.raw_modules (23));
  s30_try "cap23" (fun () -> string_of_int (Q.data_capacity (23)));
  s30_pi "raw24" (Q.raw_modules (24));
  s30_try "cap24" (fun () -> string_of_int (Q.data_capacity (24)));
  s30_pi "raw25" (Q.raw_modules (25));
  s30_try "cap25" (fun () -> string_of_int (Q.data_capacity (25)));
  s30_pi "raw26" (Q.raw_modules (26));
  s30_try "cap26" (fun () -> string_of_int (Q.data_capacity (26)));
  s30_pi "raw27" (Q.raw_modules (27));
  s30_try "cap27" (fun () -> string_of_int (Q.data_capacity (27)));
  s30_pi "raw28" (Q.raw_modules (28));
  s30_try "cap28" (fun () -> string_of_int (Q.data_capacity (28)));
  s30_pi "raw29" (Q.raw_modules (29));
  s30_try "cap29" (fun () -> string_of_int (Q.data_capacity (29)));
  s30_pi "raw30" (Q.raw_modules (30));
  s30_try "cap30" (fun () -> string_of_int (Q.data_capacity (30)));
  s30_pi "raw31" (Q.raw_modules (31));
  s30_try "cap31" (fun () -> string_of_int (Q.data_capacity (31)));
  s30_pi "raw32" (Q.raw_modules (32));
  s30_try "cap32" (fun () -> string_of_int (Q.data_capacity (32)));
  s30_pi "raw33" (Q.raw_modules (33));
  s30_try "cap33" (fun () -> string_of_int (Q.data_capacity (33)));
  s30_pi "raw34" (Q.raw_modules (34));
  s30_try "cap34" (fun () -> string_of_int (Q.data_capacity (34)));
  s30_pi "raw35" (Q.raw_modules (35));
  s30_try "cap35" (fun () -> string_of_int (Q.data_capacity (35)));
  s30_pi "raw36" (Q.raw_modules (36));
  s30_try "cap36" (fun () -> string_of_int (Q.data_capacity (36)));
  s30_pi "raw37" (Q.raw_modules (37));
  s30_try "cap37" (fun () -> string_of_int (Q.data_capacity (37)));
  s30_pi "raw38" (Q.raw_modules (38));
  s30_try "cap38" (fun () -> string_of_int (Q.data_capacity (38)));
  s30_pi "raw39" (Q.raw_modules (39));
  s30_try "cap39" (fun () -> string_of_int (Q.data_capacity (39)));
  s30_pi "raw40" (Q.raw_modules (40));
  s30_try "cap40" (fun () -> string_of_int (Q.data_capacity (40)));
  s30_pi "raw41" (Q.raw_modules (41));
  s30_try "cap41" (fun () -> string_of_int (Q.data_capacity (41)));
  s30_pi "raw42" (Q.raw_modules (42));
  s30_try "cap42" (fun () -> string_of_int (Q.data_capacity (42)));
  s30_pi "raw1m" (Q.raw_modules (1000000));
  s30_pi "rawmax" (Q.raw_modules (4611686018427387903));
  s30_pi "rawmin" (Q.raw_modules (-4611686018427387904));
  s30_try "mask-1" (fun () -> s30_mask_grid Q.masks.(-1));
  s30_try "mask0" (fun () -> s30_mask_grid Q.masks.(0));
  s30_try "mask1" (fun () -> s30_mask_grid Q.masks.(1));
  s30_try "mask2" (fun () -> s30_mask_grid Q.masks.(2));
  s30_try "mask3" (fun () -> s30_mask_grid Q.masks.(3));
  s30_try "mask4" (fun () -> s30_mask_grid Q.masks.(4));
  s30_try "mask5" (fun () -> s30_mask_grid Q.masks.(5));
  s30_try "mask6" (fun () -> s30_mask_grid Q.masks.(6));
  s30_try "mask7" (fun () -> s30_mask_grid Q.masks.(7));
  s30_try "mask8" (fun () -> s30_mask_grid Q.masks.(8));
  s30_pb "mask0-neg" (Q.masks.(0) (-3) (-2));
  s30_pb "mask0-maxmax" (Q.masks.(0) (4611686018427387903) (4611686018427387903));
  s30_pb "mask0-max0" (Q.masks.(0) (4611686018427387903) (0));
  s30_pb "mask0-minmin" (Q.masks.(0) (-4611686018427387904) (-4611686018427387904));
  s30_pb "mask1-neg" (Q.masks.(1) (-3) (-2));
  s30_pb "mask1-maxmax" (Q.masks.(1) (4611686018427387903) (4611686018427387903));
  s30_pb "mask1-max0" (Q.masks.(1) (4611686018427387903) (0));
  s30_pb "mask1-minmin" (Q.masks.(1) (-4611686018427387904) (-4611686018427387904));
  s30_pb "mask2-neg" (Q.masks.(2) (-3) (-2));
  s30_pb "mask2-maxmax" (Q.masks.(2) (4611686018427387903) (4611686018427387903));
  s30_pb "mask2-max0" (Q.masks.(2) (4611686018427387903) (0));
  s30_pb "mask2-minmin" (Q.masks.(2) (-4611686018427387904) (-4611686018427387904));
  s30_pb "mask3-neg" (Q.masks.(3) (-3) (-2));
  s30_pb "mask3-maxmax" (Q.masks.(3) (4611686018427387903) (4611686018427387903));
  s30_pb "mask3-max0" (Q.masks.(3) (4611686018427387903) (0));
  s30_pb "mask3-minmin" (Q.masks.(3) (-4611686018427387904) (-4611686018427387904));
  s30_pb "mask4-neg" (Q.masks.(4) (-3) (-2));
  s30_pb "mask4-maxmax" (Q.masks.(4) (4611686018427387903) (4611686018427387903));
  s30_pb "mask4-max0" (Q.masks.(4) (4611686018427387903) (0));
  s30_pb "mask4-minmin" (Q.masks.(4) (-4611686018427387904) (-4611686018427387904));
  s30_pb "mask5-neg" (Q.masks.(5) (-3) (-2));
  s30_pb "mask5-maxmax" (Q.masks.(5) (4611686018427387903) (4611686018427387903));
  s30_pb "mask5-max0" (Q.masks.(5) (4611686018427387903) (0));
  s30_pb "mask5-minmin" (Q.masks.(5) (-4611686018427387904) (-4611686018427387904));
  s30_pb "mask6-neg" (Q.masks.(6) (-3) (-2));
  s30_pb "mask6-maxmax" (Q.masks.(6) (4611686018427387903) (4611686018427387903));
  s30_pb "mask6-max0" (Q.masks.(6) (4611686018427387903) (0));
  s30_pb "mask6-minmin" (Q.masks.(6) (-4611686018427387904) (-4611686018427387904));
  s30_pb "mask7-neg" (Q.masks.(7) (-3) (-2));
  s30_pb "mask7-maxmax" (Q.masks.(7) (4611686018427387903) (4611686018427387903));
  s30_pb "mask7-max0" (Q.masks.(7) (4611686018427387903) (0));
  s30_pb "mask7-minmin" (Q.masks.(7) (-4611686018427387904) (-4611686018427387904));
  s30_pi "bch-8-10-1335" (Q.bch (8) (10) (1335));
  s30_pi "bch-15-10-1335" (Q.bch (15) (10) (1335));
  s30_pi "bch-7-12-7973" (Q.bch (7) (12) (7973));
  s30_pi "bch-40-12-7973" (Q.bch (40) (12) (7973));
  s30_pi "bch-0-10-1335" (Q.bch (0) (10) (1335));
  s30_pi "bch-5-0-1335" (Q.bch (5) (0) (1335));
  s30_pi "bch-5--1-1335" (Q.bch (5) (-1) (1335));
  s30_pi "bch-5--63-1335" (Q.bch (5) (-63) (1335));
  s30_pi "bch-1-62-1335" (Q.bch (1) (62) (1335));
  s30_pi "bch-1-63-1335" (Q.bch (1) (63) (1335));
  s30_pi "bch-1-64-1335" (Q.bch (1) (64) (1335));
  s30_pi "bch--1-10-1335" (Q.bch (-1) (10) (1335));
  s30_pi "bch-4611686018427387903-10-1335" (Q.bch (4611686018427387903) (10) (1335));
  s30_pi "bch-3-10-0" (Q.bch (3) (10) (0));
  s30_pi "bch-3-10--1" (Q.bch (3) (10) (-1));
  s30_pi "bch-100-1-2" (Q.bch (100) (1) (2));
  s30_pi "bch-100-2-3" (Q.bch (100) (2) (3));
  s30_pi "mul-0-0" (Q.multiply (0) (0));
  s30_pi "mul-1-1" (Q.multiply (1) (1));
  s30_pi "mul-2-128" (Q.multiply (2) (128));
  s30_pi "mul-255-255" (Q.multiply (255) (255));
  s30_pi "mul-83-202" (Q.multiply (83) (202));
  s30_pi "mul-256-2" (Q.multiply (256) (2));
  s30_pi "mul-2-256" (Q.multiply (2) (256));
  s30_pi "mul--1-2" (Q.multiply (-1) (2));
  s30_pi "mul-2--1" (Q.multiply (2) (-1));
  s30_pi "mul-4611686018427387903-3" (Q.multiply (4611686018427387903) (3));
  s30_pi "mul-3-4611686018427387903" (Q.multiply (3) (4611686018427387903));
  s30_pi "mul-1000000-1000000" (Q.multiply (1000000) (1000000));
  s30_pi "mul-11-7" (Q.multiply (11) (7));
  s30_pi "mul-48-98" (Q.multiply (48) (98));
  s30_pi "mul-85-189" (Q.multiply (85) (189));
  s30_pi "mul-122-24" (Q.multiply (122) (24));
  s30_pi "mul-159-115" (Q.multiply (159) (115));
  s30_pi "mul-196-206" (Q.multiply (196) (206));
  s30_pi "mul-233-41" (Q.multiply (233) (41));
  s30_pi "mul-14-132" (Q.multiply (14) (132));
  s30_pi "mul-51-223" (Q.multiply (51) (223));
  s30_pi "mul-88-58" (Q.multiply (88) (58));
  s30_pi "mul-125-149" (Q.multiply (125) (149));
  s30_pi "mul-162-240" (Q.multiply (162) (240));
  s30_pi "mul-199-75" (Q.multiply (199) (75));
  s30_pi "mul-236-166" (Q.multiply (236) (166));
  s30_pi "mul-17-1" (Q.multiply (17) (1));
  s30_pi "mul-54-92" (Q.multiply (54) (92));
  s30_try "align--14--39" (fun () -> s30_ints (Q.alignment_positions (-14) (-39)));
  s30_try "align--14-0" (fun () -> s30_ints (Q.alignment_positions (-14) (0)));
  s30_try "align--14-21" (fun () -> s30_ints (Q.alignment_positions (-14) (21)));
  s30_try "align--8--15" (fun () -> s30_ints (Q.alignment_positions (-8) (-15)));
  s30_try "align--8-0" (fun () -> s30_ints (Q.alignment_positions (-8) (0)));
  s30_try "align--8-21" (fun () -> s30_ints (Q.alignment_positions (-8) (21)));
  s30_try "align--7--11" (fun () -> s30_ints (Q.alignment_positions (-7) (-11)));
  s30_try "align--7-0" (fun () -> s30_ints (Q.alignment_positions (-7) (0)));
  s30_try "align--7-21" (fun () -> s30_ints (Q.alignment_positions (-7) (21)));
  s30_try "align--1-13" (fun () -> s30_ints (Q.alignment_positions (-1) (13)));
  s30_try "align--1-0" (fun () -> s30_ints (Q.alignment_positions (-1) (0)));
  s30_try "align--1-21" (fun () -> s30_ints (Q.alignment_positions (-1) (21)));
  s30_try "align-0-17" (fun () -> s30_ints (Q.alignment_positions (0) (17)));
  s30_try "align-0-0" (fun () -> s30_ints (Q.alignment_positions (0) (0)));
  s30_try "align-0-21" (fun () -> s30_ints (Q.alignment_positions (0) (21)));
  s30_try "align-1-21" (fun () -> s30_ints (Q.alignment_positions (1) (21)));
  s30_try "align-1-0" (fun () -> s30_ints (Q.alignment_positions (1) (0)));
  s30_try "align-1-21" (fun () -> s30_ints (Q.alignment_positions (1) (21)));
  s30_try "align-2-25" (fun () -> s30_ints (Q.alignment_positions (2) (25)));
  s30_try "align-2-0" (fun () -> s30_ints (Q.alignment_positions (2) (0)));
  s30_try "align-2-21" (fun () -> s30_ints (Q.alignment_positions (2) (21)));
  s30_try "align-6-41" (fun () -> s30_ints (Q.alignment_positions (6) (41)));
  s30_try "align-6-0" (fun () -> s30_ints (Q.alignment_positions (6) (0)));
  s30_try "align-6-21" (fun () -> s30_ints (Q.alignment_positions (6) (21)));
  s30_try "align-7-45" (fun () -> s30_ints (Q.alignment_positions (7) (45)));
  s30_try "align-7-0" (fun () -> s30_ints (Q.alignment_positions (7) (0)));
  s30_try "align-7-21" (fun () -> s30_ints (Q.alignment_positions (7) (21)));
  s30_try "align-13-69" (fun () -> s30_ints (Q.alignment_positions (13) (69)));
  s30_try "align-13-0" (fun () -> s30_ints (Q.alignment_positions (13) (0)));
  s30_try "align-13-21" (fun () -> s30_ints (Q.alignment_positions (13) (21)));
  s30_try "align-14-73" (fun () -> s30_ints (Q.alignment_positions (14) (73)));
  s30_try "align-14-0" (fun () -> s30_ints (Q.alignment_positions (14) (0)));
  s30_try "align-14-21" (fun () -> s30_ints (Q.alignment_positions (14) (21)));
  s30_try "align-20-97" (fun () -> s30_ints (Q.alignment_positions (20) (97)));
  s30_try "align-20-0" (fun () -> s30_ints (Q.alignment_positions (20) (0)));
  s30_try "align-20-21" (fun () -> s30_ints (Q.alignment_positions (20) (21)));
  s30_try "align-21-101" (fun () -> s30_ints (Q.alignment_positions (21) (101)));
  s30_try "align-21-0" (fun () -> s30_ints (Q.alignment_positions (21) (0)));
  s30_try "align-21-21" (fun () -> s30_ints (Q.alignment_positions (21) (21)));
  s30_try "align-27-125" (fun () -> s30_ints (Q.alignment_positions (27) (125)));
  s30_try "align-27-0" (fun () -> s30_ints (Q.alignment_positions (27) (0)));
  s30_try "align-27-21" (fun () -> s30_ints (Q.alignment_positions (27) (21)));
  s30_try "align-28-129" (fun () -> s30_ints (Q.alignment_positions (28) (129)));
  s30_try "align-28-0" (fun () -> s30_ints (Q.alignment_positions (28) (0)));
  s30_try "align-28-21" (fun () -> s30_ints (Q.alignment_positions (28) (21)));
  s30_try "align-32-145" (fun () -> s30_ints (Q.alignment_positions (32) (145)));
  s30_try "align-32-0" (fun () -> s30_ints (Q.alignment_positions (32) (0)));
  s30_try "align-32-21" (fun () -> s30_ints (Q.alignment_positions (32) (21)));
  s30_try "align-34-153" (fun () -> s30_ints (Q.alignment_positions (34) (153)));
  s30_try "align-34-0" (fun () -> s30_ints (Q.alignment_positions (34) (0)));
  s30_try "align-34-21" (fun () -> s30_ints (Q.alignment_positions (34) (21)));
  s30_try "align-35-157" (fun () -> s30_ints (Q.alignment_positions (35) (157)));
  s30_try "align-35-0" (fun () -> s30_ints (Q.alignment_positions (35) (0)));
  s30_try "align-35-21" (fun () -> s30_ints (Q.alignment_positions (35) (21)));
  s30_try "align-40-177" (fun () -> s30_ints (Q.alignment_positions (40) (177)));
  s30_try "align-40-0" (fun () -> s30_ints (Q.alignment_positions (40) (0)));
  s30_try "align-40-21" (fun () -> s30_ints (Q.alignment_positions (40) (21)));
  s30_try "align-41-181" (fun () -> s30_ints (Q.alignment_positions (41) (181)));
  s30_try "align-41-0" (fun () -> s30_ints (Q.alignment_positions (41) (0)));
  s30_try "align-41-21" (fun () -> s30_ints (Q.alignment_positions (41) (21)));
  s30_try "align-100-417" (fun () -> s30_ints (Q.alignment_positions (100) (417)));
  s30_try "align-100-0" (fun () -> s30_ints (Q.alignment_positions (100) (0)));
  s30_try "align-100-21" (fun () -> s30_ints (Q.alignment_positions (100) (21)));
  s30_try "divisor-1" (fun () -> s30_ints (Array.to_list (Q.reed_solomon_divisor (-1))));
  s30_try "divisor0" (fun () -> s30_ints (Array.to_list (Q.reed_solomon_divisor (0))));
  s30_try "divisor1" (fun () -> s30_ints (Array.to_list (Q.reed_solomon_divisor (1))));
  s30_try "divisor2" (fun () -> s30_ints (Array.to_list (Q.reed_solomon_divisor (2))));
  s30_try "divisor7" (fun () -> s30_ints (Array.to_list (Q.reed_solomon_divisor (7))));
  s30_try "divisor10" (fun () -> s30_ints (Array.to_list (Q.reed_solomon_divisor (10))));
  s30_try "divisor18" (fun () -> s30_ints (Array.to_list (Q.reed_solomon_divisor (18))));
  s30_try "divisor30" (fun () -> s30_ints (Array.to_list (Q.reed_solomon_divisor (30))));
  s30_try "divisor40" (fun () -> s30_ints (Array.to_list (Q.reed_solomon_divisor (40))));
  s30_try "rem-e-e" (fun () -> s30_ints (Array.to_list (Q.reed_solomon_remainder [] [||])));
  s30_try "rem-1-e" (fun () -> s30_ints (Array.to_list (Q.reed_solomon_remainder [1] [||])));
  s30_try "rem-e-12" (fun () -> s30_ints (Array.to_list (Q.reed_solomon_remainder [] [|1;2|])));
  s30_try "rem-123-12" (fun () -> s30_ints (Array.to_list (Q.reed_solomon_remainder [1;2;3] [|1;2|])));
  s30_try "rem-bin" (fun () -> s30_ints (Array.to_list (Q.reed_solomon_remainder [255;0;128] [|87;229;146|])));
  s30_try "rem-big" (fun () -> s30_ints (Array.to_list (Q.reed_solomon_remainder [300;-1] [|1;2|])));
  s30_try "rem-neg" (fun () -> s30_ints (Array.to_list (Q.reed_solomon_remainder [-5;4611686018427387903] [|3;-2|])));
  s30_try "dcw-empty" (fun () -> s30_ints (Q.data_codewords "" (1)));
  s30_try "dcw-A" (fun () -> s30_ints (Q.data_codewords "A" (1)));
  s30_try "dcw-hello" (fun () -> s30_ints (Q.data_codewords "HELLO WORLD" (1)));
  s30_try "dcw-exact17" (fun () -> s30_ints (Q.data_codewords (s30_rep 65 17) (1)));
  s30_try "dcw-over18" (fun () -> s30_ints (Q.data_codewords (s30_rep 65 18) (1)));
  s30_try "dcw-exact17v2" (fun () -> s30_ints (Q.data_codewords (s30_rep 65 17) (2)));
  s30_try "dcw-v9max" (fun () -> s30_ints (Q.data_codewords (s30_rep 66 230) (9)));
  s30_try "dcw-v9over" (fun () -> s30_ints (Q.data_codewords (s30_rep 66 231) (9)));
  s30_try "dcw-v10len" (fun () -> s30_ints (Q.data_codewords (s30_rep 66 231) (10)));
  s30_try "dcw-empty-v0" (fun () -> s30_ints (Q.data_codewords "" (0)));
  s30_try "dcw-empty-v41" (fun () -> s30_ints (Q.data_codewords "" (41)));
  s30_try "dcw-empty-vneg" (fun () -> s30_ints (Q.data_codewords "" (-1)));
  s30_try "dcw-bin" (fun () -> s30_ints (Q.data_codewords "\x00\xff\x80\x01" (1)));
  s30_try "dcw-pat-v5" (fun () -> s30_ints (Q.data_codewords (s30_pat 106 7) (5)));
  s30_try "dcw-pat-v5over" (fun () -> s30_ints (Q.data_codewords (s30_pat 107 7) (5)));
  s30_try "aec-v1" (fun () -> s30_ints (Q.add_error_correction (Q.data_codewords "HELLO" (1)) 1));
  s30_try "aec-v6max" (fun () -> s30_ints (Q.add_error_correction (Q.data_codewords (s30_rep 67 134) (6)) 6));
  s30_try "aec-v10" (fun () -> s30_ints (Q.add_error_correction (Q.data_codewords (s30_pat 271 3) (10)) 10));
  s30_try "aec-v40max" (fun () -> s30_ints (Q.add_error_correction (Q.data_codewords (s30_rep 68 2953) (40)) 40));
  s30_try "aec-short" (fun () -> s30_ints (Q.add_error_correction [1;2] (1)));
  s30_try "aec-empty" (fun () -> s30_ints (Q.add_error_correction [] (1)));
  s30_try "aec-long" (fun () -> s30_ints (Q.add_error_correction [0;1;2;3;4;5;6;7;8;9;10;11;12;13;14;15;16;17;18;19;20;21;22;23;24;25;26;27;28;29;30;31;32;33;34;35;36;37;38;39;40;41;42;43;44;45;46;47;48;49;50;51;52;53;54;55;56;57;58;59;60;61;62;63;64;65;66;67;68;69;70;71;72;73;74;75;76;77;78;79;80;81;82;83;84;85;86;87;88;89;90;91;92;93;94;95;96;97;98;99] (1)));
  s30_try "aec-v0" (fun () -> s30_ints (Q.add_error_correction [] (0)));
  s30_try "aec-v41" (fun () -> s30_ints (Q.add_error_correction [] (41)));
  s30_try "aec-negvals" (fun () -> s30_ints (Q.add_error_correction [-1;256;300;7;7;7;7;7;7;7;7;7;7;7;7;7;7;7;7] (1)));
  s30_format "fmt0" 0 21;
  s30_format "fmt1" 1 21;
  s30_format "fmt2" 2 21;
  s30_format "fmt3" 3 21;
  s30_format "fmt4" 4 21;
  s30_format "fmt5" 5 21;
  s30_format "fmt6" 6 21;
  s30_format "fmt7" 7 21;
  s30_format_calls "fmt8" (8) (21);
  s30_format_calls "fmtneg" (-1) (21);
  s30_format_calls "fmt100" (100) (21);
  s30_format_calls "fmt5" (3) (5);
  s30_format_calls "fmt0" (0) (0);
  s30_format_calls "fmtnegsize" (2) (-3);
  s30_format_calls "fmt45" (5) (45);
  s30_rows "fmt0rows" (s30_format_grid 0 21);
  s30_rows "fmt7rows" (s30_format_grid 7 21);
  s30_funcpat "func1" 1 21;
  s30_funcpat "func2" 2 25;
  s30_funcpat "func6" 6 41;
  s30_funcpat "func7" 7 45;
  s30_funcpat "func10" 10 57;
  s30_funcpat "func32" 32 145;
  s30_funcpat "func40" 40 177;
  s30_funcpat "func-neg7" (-7) (21);
  s30_funcpat "func-neg14" (-14) (21);
  s30_funcpat "func-v1s10" (1) (10);
  s30_funcpat "func-v7s10" (7) (10);
  s30_funcpat "func-v0" (0) (17);
  s30_funcpat "func-v41" (41) (181);
  s30_funcpat_rows "func1rows" 1 21;
  s30_funcpat_rows "func7rows" 7 45;
  s30_drawcw "dcw2-5-none" ["00000";"00000";"00000";"00000";"00000"] ["00000";"00000";"00000";"00000";"00000"] [255;128];
  s30_drawcw "dcw2-5-allres" ["00000";"00000";"00000";"00000";"00000"] ["11111";"11111";"11111";"11111";"11111"] [255];
  s30_drawcw "dcw2-1" ["0"] ["0"] [255];
  s30_drawcw "dcw2-0" [] [] [255];
  s30_drawcw "dcw2-7" ["0000000";"0000000";"0000000";"0000000";"0000000";"0000000";"0000000"] ["0000000";"0000000";"0000000";"0000000";"0000000";"0000000";"0000000"] [170;85;255;0];
  s30_drawcw "dcw2-negcw" ["00000";"00000";"00000";"00000";"00000"] ["00000";"00000";"00000";"00000";"00000"] [-1;256;300];
  s30_drawcw "dcw2-checker-res" ["0000000";"0000000";"0000000";"0000000";"0000000";"0000000";"0000000"] ["1010101";"0101010";"1010101";"0101010";"1010101";"0101010";"1010101"] [255;255;255;255;255;255;255;255;255;255];
  s30_drawcw "dcw2-longcw" ["000";"000";"000"] ["000";"000";"000"] [255;255;255;255;255;255;255;255;255;255;255;255;255;255;255;255;255;255;255;255];
  s30_drawcw "dcw2-emptycw" ["00000";"00000";"00000";"00000";"00000"] ["00000";"00000";"00000";"00000";"00000"] [];
  s30_drawcw "dcw2-ragged-m" ["00";"0"] ["00";"00"] [255];
  s30_drawcw "dcw2-ragged-r" ["00";"00"] ["00";"0"] [255];
  s30_drawcw "dcw2-short-r" ["000";"000";"000"] ["000"] [255;255];
  s30_drawcw "dcw2-preset" ["11111";"11111";"11111";"11111";"11111"] ["00000";"00000";"00000";"00000";"00000"] [0];
  s30_pi "lp-empty" (Q.line_penalty (s30_parse_row ""));
  s30_pi "lp-one-dark" (Q.line_penalty (s30_parse_row "1"));
  s30_pi "lp-one-light" (Q.line_penalty (s30_parse_row "0"));
  s30_pi "lp-5dark" (Q.line_penalty (s30_parse_row "11111"));
  s30_pi "lp-6dark" (Q.line_penalty (s30_parse_row "111111"));
  s30_pi "lp-21light" (Q.line_penalty (s30_parse_row "000000000000000000000"));
  s30_pi "lp-21dark" (Q.line_penalty (s30_parse_row "111111111111111111111"));
  s30_pi "lp-alt21" (Q.line_penalty (s30_parse_row "101010101010101010101"));
  s30_pi "lp-finder" (Q.line_penalty (s30_parse_row "00001011101010000"));
  s30_pi "lp-finder-edge" (Q.line_penalty (s30_parse_row "10111010000"));
  s30_pi "lp-runs" (Q.line_penalty (s30_parse_row "1111100000111111000001111111"));
  s30_try "pen-empty" (fun () -> string_of_int (Q.penalty (s30_parse [])));
  s30_try "pen-1dark" (fun () -> string_of_int (Q.penalty (s30_parse ["1"])));
  s30_try "pen-1light" (fun () -> string_of_int (Q.penalty (s30_parse ["0"])));
  s30_try "pen-2x2dark" (fun () -> string_of_int (Q.penalty (s30_parse ["11";"11"])));
  s30_try "pen-21light" (fun () -> string_of_int (Q.penalty (s30_parse ["000000000000000000000";"000000000000000000000";"000000000000000000000";"000000000000000000000";"000000000000000000000";"000000000000000000000";"000000000000000000000";"000000000000000000000";"000000000000000000000";"000000000000000000000";"000000000000000000000";"000000000000000000000";"000000000000000000000";"000000000000000000000";"000000000000000000000";"000000000000000000000";"000000000000000000000";"000000000000000000000";"000000000000000000000";"000000000000000000000";"000000000000000000000"])));
  s30_try "pen-21dark" (fun () -> string_of_int (Q.penalty (s30_parse ["111111111111111111111";"111111111111111111111";"111111111111111111111";"111111111111111111111";"111111111111111111111";"111111111111111111111";"111111111111111111111";"111111111111111111111";"111111111111111111111";"111111111111111111111";"111111111111111111111";"111111111111111111111";"111111111111111111111";"111111111111111111111";"111111111111111111111";"111111111111111111111";"111111111111111111111";"111111111111111111111";"111111111111111111111";"111111111111111111111";"111111111111111111111"])));
  s30_try "pen-checker21" (fun () -> string_of_int (Q.penalty (s30_parse ["101010101010101010101";"010101010101010101010";"101010101010101010101";"010101010101010101010";"101010101010101010101";"010101010101010101010";"101010101010101010101";"010101010101010101010";"101010101010101010101";"010101010101010101010";"101010101010101010101";"010101010101010101010";"101010101010101010101";"010101010101010101010";"101010101010101010101";"010101010101010101010";"101010101010101010101";"010101010101010101010";"101010101010101010101";"010101010101010101010";"101010101010101010101"])));
  s30_try "pen-ragged" (fun () -> string_of_int (Q.penalty (s30_parse ["10";"1"])));
  s30_try "pen-rect35" (fun () -> string_of_int (Q.penalty (s30_parse ["11111";"11111";"11111"])));
  s30_try "pen-rect53" (fun () -> string_of_int (Q.penalty (s30_parse ["111";"111";"111";"111";"111"])));
  s30_try "pen-mixed" (fun () -> string_of_int (Q.penalty (s30_parse ["101";"010";"101"])));
  s30_try "border0" (fun () -> s30_rows_str (Q.add_border (s30_parse ["101";"010";"110"]) (0)));
  s30_try "border1" (fun () -> s30_rows_str (Q.add_border (s30_parse ["101";"010";"110"]) (1)));
  s30_try "border2" (fun () -> s30_rows_str (Q.add_border (s30_parse ["101";"010";"110"]) (2)));
  s30_try "border-1" (fun () -> s30_rows_str (Q.add_border (s30_parse ["101";"010";"110"]) (-1)));
  s30_try "border-2" (fun () -> s30_rows_str (Q.add_border (s30_parse ["101";"010";"110"]) (-2)));
  s30_try "border-10" (fun () -> s30_rows_str (Q.add_border (s30_parse ["101";"010";"110"]) (-10)));
  s30_try "border-empty1" (fun () -> s30_rows_str (Q.add_border (s30_parse []) (1)));
  s30_try "border-empty0" (fun () -> s30_rows_str (Q.add_border (s30_parse []) (0)));
  s30_try "border-emptyneg" (fun () -> s30_rows_str (Q.add_border (s30_parse []) (-1)));
  s30_try "border-ragged0" (fun () -> s30_rows_str (Q.add_border (s30_parse ["11";"1"]) (0)));
  s30_try "border-ragged1" (fun () -> s30_rows_str (Q.add_border (s30_parse ["11";"1"]) (1)));
  s30_try "border-longrow" (fun () -> s30_rows_str (Q.add_border (s30_parse ["111";"111"]) (0)));
  s30_p "esc-empty" (s30_hex (Q.escape_attribute ""));
  s30_p "esc-plain" (s30_hex (Q.escape_attribute "plain"));
  s30_p "esc-specials" (s30_hex (Q.escape_attribute "a&b\x22c<d>e"));
  s30_p "esc-single" (s30_hex (Q.escape_attribute "'single'"));
  s30_p "esc-bin" (s30_hex (Q.escape_attribute "\x00\xff&"));
  s30_p "esc-already" (s30_hex (Q.escape_attribute "&amp; already"));
  s30_p "esc-all" (s30_hex (Q.escape_attribute "&\x22<>&\x22<>"));
  s30_enc "enc-empty" "";
  s30_enc "enc-a" "a";
  s30_enc "enc-hello" "HELLO WORLD";
  s30_enc "enc-url" "https://example.com/path?q=1&r=2";
  s30_enc "enc-utf8" "caf\xc3\xa9 \xe4\xb8\xad\xe6\x96\x87 \xf0\x9f\x8e\x89";
  s30_enc "enc-bin256" (String.init 256 Char.chr);
  s30_enc "enc-nuls" (s30_rep 0 20);
  s30_enc "enc-spaces" (s30_rep 32 17);
  s30_enc "enc-newlines" "line1\x0aline2\x0d\x0a\x09tab";
  s30_enc "enc-v1max" (s30_rep 65 17);
  s30_enc "enc-v1max1" (s30_rep 65 18);
  s30_enc "enc-v2max" (s30_rep 65 32);
  s30_enc "enc-v2max1" (s30_rep 65 33);
  s30_enc "enc-v3max" (s30_rep 65 53);
  s30_enc "enc-v3max1" (s30_rep 65 54);
  s30_enc "enc-v4max" (s30_rep 65 78);
  s30_enc "enc-v4max1" (s30_rep 65 79);
  s30_enc "enc-v5max" (s30_rep 65 106);
  s30_enc "enc-v5max1" (s30_rep 65 107);
  s30_enc "enc-v6max" (s30_rep 65 134);
  s30_enc "enc-v6max1" (s30_rep 65 135);
  s30_enc "enc-v7max" (s30_rep 65 154);
  s30_enc "enc-v7max1" (s30_rep 65 155);
  s30_enc "enc-v8max" (s30_rep 65 192);
  s30_enc "enc-v8max1" (s30_rep 65 193);
  s30_enc "enc-v9max" (s30_rep 65 230);
  s30_enc "enc-v9max1" (s30_rep 65 231);
  s30_enc "enc-v10max" (s30_rep 65 271);
  s30_enc "enc-v10max1" (s30_rep 65 272);
  s30_enc "enc-v11max" (s30_rep 65 321);
  s30_enc "enc-v11max1" (s30_rep 65 322);
  s30_enc "enc-v12max" (s30_rep 65 367);
  s30_enc "enc-v12max1" (s30_rep 65 368);
  s30_enc "enc-v13max" (s30_rep 65 425);
  s30_enc "enc-v13max1" (s30_rep 65 426);
  s30_enc "enc-v14max" (s30_rep 65 458);
  s30_enc "enc-v14max1" (s30_rep 65 459);
  s30_enc "enc-v15max" (s30_rep 65 520);
  s30_enc "enc-v15max1" (s30_rep 65 521);
  s30_enc "enc-v16max" (s30_rep 65 586);
  s30_enc "enc-v16max1" (s30_rep 65 587);
  s30_enc "enc-v17max" (s30_rep 65 644);
  s30_enc "enc-v17max1" (s30_rep 65 645);
  s30_enc "enc-v18max" (s30_rep 65 718);
  s30_enc "enc-v18max1" (s30_rep 65 719);
  s30_enc "enc-v19max" (s30_rep 65 792);
  s30_enc "enc-v19max1" (s30_rep 65 793);
  s30_enc "enc-v20max" (s30_rep 65 858);
  s30_enc "enc-v20max1" (s30_rep 65 859);
  s30_enc "enc-v21max" (s30_rep 65 929);
  s30_enc "enc-v21max1" (s30_rep 65 930);
  s30_enc "enc-v22max" (s30_rep 65 1003);
  s30_enc "enc-v22max1" (s30_rep 65 1004);
  s30_enc "enc-v23max" (s30_rep 65 1091);
  s30_enc "enc-v23max1" (s30_rep 65 1092);
  s30_enc "enc-v24max" (s30_rep 65 1171);
  s30_enc "enc-v24max1" (s30_rep 65 1172);
  s30_enc "enc-v25max" (s30_rep 65 1273);
  s30_enc "enc-v25max1" (s30_rep 65 1274);
  s30_enc "enc-v26max" (s30_rep 65 1367);
  s30_enc "enc-v26max1" (s30_rep 65 1368);
  s30_enc "enc-v27max" (s30_rep 65 1465);
  s30_enc "enc-v27max1" (s30_rep 65 1466);
  s30_enc "enc-v28max" (s30_rep 65 1528);
  s30_enc "enc-v28max1" (s30_rep 65 1529);
  s30_enc "enc-v29max" (s30_rep 65 1628);
  s30_enc "enc-v29max1" (s30_rep 65 1629);
  s30_enc "enc-v30max" (s30_rep 65 1732);
  s30_enc "enc-v30max1" (s30_rep 65 1733);
  s30_enc "enc-v31max" (s30_rep 65 1840);
  s30_enc "enc-v31max1" (s30_rep 65 1841);
  s30_enc "enc-v32max" (s30_rep 65 1952);
  s30_enc "enc-v32max1" (s30_rep 65 1953);
  s30_enc "enc-v33max" (s30_rep 65 2068);
  s30_enc "enc-v33max1" (s30_rep 65 2069);
  s30_enc "enc-v34max" (s30_rep 65 2188);
  s30_enc "enc-v34max1" (s30_rep 65 2189);
  s30_enc "enc-v35max" (s30_rep 65 2303);
  s30_enc "enc-v35max1" (s30_rep 65 2304);
  s30_enc "enc-v36max" (s30_rep 65 2431);
  s30_enc "enc-v36max1" (s30_rep 65 2432);
  s30_enc "enc-v37max" (s30_rep 65 2563);
  s30_enc "enc-v37max1" (s30_rep 65 2564);
  s30_enc "enc-v38max" (s30_rep 65 2699);
  s30_enc "enc-v38max1" (s30_rep 65 2700);
  s30_enc "enc-v39max" (s30_rep 65 2809);
  s30_enc "enc-v39max1" (s30_rep 65 2810);
  s30_enc "enc-v40max" (s30_rep 65 2953);
  s30_enc "enc-v40max1" (s30_rep 65 2954);
  s30_enc "enc-pat-v1" (s30_pat 17 1);
  s30_enc "enc-pat-v5" (s30_pat 106 5);
  s30_enc "enc-pat-v9" (s30_pat 230 9);
  s30_enc "enc-pat-v10" (s30_pat 271 10);
  s30_enc "enc-pat-v20" (s30_pat 858 20);
  s30_enc "enc-pat-v32" (s30_pat 1952 32);
  s30_enc "enc-pat-v40" (s30_pat 2953 40);
  s30_enc "enc-maskprobe0" (Printf.sprintf "mask-probe-0-%s" (String.make 0 'x'));
  s30_enc "enc-maskprobe1" (Printf.sprintf "mask-probe-1-%s" (String.make 1 'x'));
  s30_enc "enc-maskprobe2" (Printf.sprintf "mask-probe-2-%s" (String.make 2 'x'));
  s30_enc "enc-maskprobe3" (Printf.sprintf "mask-probe-3-%s" (String.make 3 'x'));
  s30_enc "enc-maskprobe4" (Printf.sprintf "mask-probe-4-%s" (String.make 4 'x'));
  s30_enc "enc-maskprobe5" (Printf.sprintf "mask-probe-5-%s" (String.make 5 'x'));
  s30_enc "enc-maskprobe6" (Printf.sprintf "mask-probe-6-%s" (String.make 6 'x'));
  s30_enc "enc-maskprobe7" (Printf.sprintf "mask-probe-7-%s" (String.make 7 'x'));
  s30_enc "enc-maskprobe8" (Printf.sprintf "mask-probe-8-%s" (String.make 8 'x'));
  s30_enc "enc-maskprobe9" (Printf.sprintf "mask-probe-9-%s" (String.make 9 'x'));
  s30_enc "enc-maskprobe10" (Printf.sprintf "mask-probe-10-%s" (String.make 10 'x'));
  s30_enc "enc-maskprobe11" (Printf.sprintf "mask-probe-11-%s" (String.make 11 'x'));
  s30_enc "enc-maskprobe12" (Printf.sprintf "mask-probe-12-%s" (String.make 12 'x'));
  s30_enc "enc-maskprobe13" (Printf.sprintf "mask-probe-13-%s" (String.make 13 'x'));
  s30_enc "enc-maskprobe14" (Printf.sprintf "mask-probe-14-%s" (String.make 14 'x'));
  s30_enc "enc-maskprobe15" (Printf.sprintf "mask-probe-15-%s" (String.make 15 'x'));
  s30_enc "enc-maskprobe16" (Printf.sprintf "mask-probe-16-%s" (String.make 16 'x'));
  s30_enc "enc-maskprobe17" (Printf.sprintf "mask-probe-17-%s" (String.make 17 'x'));
  s30_enc "enc-maskprobe18" (Printf.sprintf "mask-probe-18-%s" (String.make 18 'x'));
  s30_enc "enc-maskprobe19" (Printf.sprintf "mask-probe-19-%s" (String.make 19 'x'));
  s30_enc "enc-maskprobe20" (Printf.sprintf "mask-probe-20-%s" (String.make 20 'x'));
  s30_enc "enc-maskprobe21" (Printf.sprintf "mask-probe-21-%s" (String.make 21 'x'));
  s30_enc "enc-maskprobe22" (Printf.sprintf "mask-probe-22-%s" (String.make 22 'x'));
  s30_enc "enc-maskprobe23" (Printf.sprintf "mask-probe-23-%s" (String.make 23 'x'));
  s30_enc "enc-maskprobe24" (Printf.sprintf "mask-probe-24-%s" (String.make 24 'x'));
  s30_enc "enc-maskprobe25" (Printf.sprintf "mask-probe-25-%s" (String.make 25 'x'));
  s30_enc "enc-maskprobe26" (Printf.sprintf "mask-probe-26-%s" (String.make 26 'x'));
  s30_enc "enc-maskprobe27" (Printf.sprintf "mask-probe-27-%s" (String.make 27 'x'));
  s30_enc "enc-maskprobe28" (Printf.sprintf "mask-probe-28-%s" (String.make 28 'x'));
  s30_enc "enc-maskprobe29" (Printf.sprintf "mask-probe-29-%s" (String.make 29 'x'));
  s30_enc "enc-maskprobe30" (Printf.sprintf "mask-probe-30-%s" (String.make 30 'x'));
  s30_enc "enc-maskprobe31" (Printf.sprintf "mask-probe-31-%s" (String.make 31 'x'));
  s30_enc "enc-maskprobe32" (Printf.sprintf "mask-probe-32-%s" (String.make 32 'x'));
  s30_enc "enc-maskprobe33" (Printf.sprintf "mask-probe-33-%s" (String.make 33 'x'));
  s30_enc "enc-maskprobe34" (Printf.sprintf "mask-probe-34-%s" (String.make 34 'x'));
  s30_enc "enc-maskprobe35" (Printf.sprintf "mask-probe-35-%s" (String.make 35 'x'));
  s30_enc "enc-maskprobe36" (Printf.sprintf "mask-probe-36-%s" (String.make 36 'x'));
  s30_enc "enc-maskprobe37" (Printf.sprintf "mask-probe-37-%s" (String.make 0 'x'));
  s30_enc "enc-maskprobe38" (Printf.sprintf "mask-probe-38-%s" (String.make 1 'x'));
  s30_enc "enc-maskprobe39" (Printf.sprintf "mask-probe-39-%s" (String.make 2 'x'));
  s30_enc_rows "encrows-empty" "";
  s30_enc_rows "encrows-A" "A";
  s30_enc_rows "encrows-utf8" "caf\xc3\xa9 \xe4\xb8\xad\xe6\x96\x87 \xf0\x9f\x8e\x89";
  s30_enc_rows "encrows-v7pat" (s30_pat 154 7);
  s30_enc_rows "encrows-bin256" (String.init 256 Char.chr);
  s30_try "svg-empty-default" (fun () -> s30_bytes_str (Q.render_svg ~border:(1) ~black_color:"black" ~white_color:"white" ""));
  s30_try "svg-A-border0" (fun () -> s30_bytes_str (Q.render_svg ~border:(0) ~black_color:"black" ~white_color:"white" "A"));
  s30_try "svg-A-border2" (fun () -> s30_bytes_str (Q.render_svg ~border:(2) ~black_color:"black" ~white_color:"white" "A"));
  s30_try "svg-A-neg1" (fun () -> s30_bytes_str (Q.render_svg ~border:(-1) ~black_color:"black" ~white_color:"white" "A"));
  s30_try "svg-A-neg10" (fun () -> s30_bytes_str (Q.render_svg ~border:(-10) ~black_color:"black" ~white_color:"white" "A"));
  s30_try "svg-A-neg11" (fun () -> s30_bytes_str (Q.render_svg ~border:(-11) ~black_color:"black" ~white_color:"white" "A"));
  s30_try "svg-colors" (fun () -> s30_bytes_str (Q.render_svg ~border:(1) ~black_color:"#000\x22&<>" ~white_color:"" "A"));
  s30_try "svg-bincolor" (fun () -> s30_bytes_str (Q.render_svg ~border:(1) ~black_color:"\x00\xff&" ~white_color:"\x01" "A"));
  s30_try "svg-utf8" (fun () -> s30_bytes_str (Q.render_svg ~border:(1) ~black_color:"black" ~white_color:"white" "caf\xc3\xa9"));
  s30_try "svg-big" (fun () -> s30_bytes_str (Q.render_svg ~border:(1) ~black_color:"black" ~white_color:"white" (s30_rep 65 2953)));
  s30_try "svg-toolong" (fun () -> s30_bytes_str (Q.render_svg ~border:(1) ~black_color:"black" ~white_color:"white" (s30_rep 65 2954)));
  s30_try "svg-default" (fun () -> s30_bytes_str (Q.render_svg "A"));
  s30_try "uni-empty-default" (fun () -> s30_bytes_str (Q.render_unicode_compact ~border:(1) ""));
  s30_try "uni-A-border0" (fun () -> s30_bytes_str (Q.render_unicode_compact ~border:(0) "A"));
  s30_try "uni-A-border2" (fun () -> s30_bytes_str (Q.render_unicode_compact ~border:(2) "A"));
  s30_try "uni-A-neg1" (fun () -> s30_bytes_str (Q.render_unicode_compact ~border:(-1) "A"));
  s30_try "uni-A-neg10" (fun () -> s30_bytes_str (Q.render_unicode_compact ~border:(-10) "A"));
  s30_try "uni-A-neg11" (fun () -> s30_bytes_str (Q.render_unicode_compact ~border:(-11) "A"));
  s30_try "uni-utf8" (fun () -> s30_bytes_str (Q.render_unicode_compact ~border:(1) "caf\xc3\xa9 \xe4\xb8\xad\xe6\x96\x87"));
  s30_try "uni-big" (fun () -> s30_bytes_str (Q.render_unicode_compact ~border:(1) (s30_rep 65 2953)));
  s30_try "uni-toolong" (fun () -> s30_bytes_str (Q.render_unicode_compact ~border:(1) (s30_rep 65 2954)));
  s30_try "uni-default" (fun () -> s30_bytes_str (Q.render_unicode_compact "A"));
  ()

let () =
  slice30_skill_discovery_run ();
  slice30_openapi_run ();
  slice30_qr_run ()
