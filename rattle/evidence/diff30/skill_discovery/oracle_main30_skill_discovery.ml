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
let () = slice30_skill_discovery_run ()
