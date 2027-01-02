(* Probe: pin Skill_discovery oracle semantics before porting.
   Compile beside verbatim json/global_paths/skill_discovery and
   subset stubs config_discovery/instructions/http_engine. *)
module S = Skill_discovery

let p label value = Printf.printf "%s %s\n%!" label value
let pb label value = p label (string_of_bool value)
let po label = function None -> p label "<none>" | Some s -> p label s

let root = "/tmp/s30probe"

let rec rm path =
  match (try Some (Unix.lstat path) with Unix.Unix_error _ -> None) with
  | None -> ()
  | Some info ->
      if info.Unix.st_kind = Unix.S_DIR then begin
        Array.iter (fun e -> rm (path ^ "/" ^ e)) (Sys.readdir path);
        Unix.rmdir path
      end
      else Unix.unlink path

let write path body =
  Global_paths.mkdir_p (Filename.dirname path);
  let ch = open_out_bin path in
  output_string ch body;
  close_out ch

let read path =
  let ch = open_in_bin path in
  let s = really_input_string ch (in_channel_length ch) in
  close_in ch;
  s

let tree path =
  let rec go prefix path acc =
    match (try Some (Unix.lstat path) with Unix.Unix_error _ -> None) with
    | None -> acc
    | Some info ->
        if info.Unix.st_kind = Unix.S_DIR then
          Array.fold_left
            (fun acc e -> go (prefix ^ "/" ^ e) (path ^ "/" ^ e) acc)
            (("D " ^ prefix) :: acc) (Sys.readdir path)
        else ("F " ^ prefix ^ "=" ^ read path) :: acc
  in
  String.concat ";" (List.sort compare (go "." path []))

let () =
  rm root;
  Global_paths.mkdir_p root;
  Unix.putenv "HOME" (root ^ "/home");
  List.iter (fun k -> Unix.putenv k "")
    [ "XDG_DATA_HOME"; "XDG_CACHE_HOME"; "XDG_CONFIG_HOME"; "XDG_STATE_HOME";
      "OPENCODE_CONFIG_DIR"; "OPENCODE_TEST_HOME"; "OPENCODE_DB" ];
  (* sha1_hex is Digest.string = MD5, 32 hex chars *)
  p "sha1.empty" (S.sha1_hex "");
  p "sha1.abc" (S.sha1_hex "abc");
  p "sha1.url" (S.sha1_hex "https://example.com/skills/");
  p "sha1.len" (string_of_int (String.length (S.sha1_hex "x")));
  (* origin *)
  List.iter
    (fun u -> po ("origin[" ^ u ^ "]") (S.origin u))
    [ "https://Example.COM:8443/a/b?x#y"; "http://user:pass@Host/a";
      "http://a@b@c/"; "ftp://h"; "https:///path"; "https://";
      "https:/one"; "https:noslash"; "nocolon"; ": //h/"; "://h/";
      "a+b-c.d://H/"; "HTTP://H%41/"; "http://h:80:90/"; "http://[::1]:8080/x";
      "http://h?query"; "http://h#frag"; "http://h/@at"; "http://@/x";
      "http://h\\@evil/"; ""; "/"; "http://h:80@evil/" ];
  (* encode_uri_component *)
  List.iter
    (fun u -> p ("enc[" ^ u ^ "]") (S.encode_uri_component u))
    [ "abcXYZ019-_.~!*'()"; "a b"; "a/b?c#d"; "\xc3\xa9"; "\x00\xff";
      "\"<>\\^`{|}"; "" ];
  (* decode_index *)
  let show_index label body =
    match S.decode_index body with
    | None -> p label "<none>"
    | Some skills ->
        p label
          (String.concat ";"
             (List.map
                (fun (s : S.index_skill) ->
                  s.name ^ "|"
                  ^ Option.value s.version ~default:"<none>"
                  ^ "|" ^ String.concat "," s.files)
                skills))
  in
  List.iter
    (fun (label, body) -> show_index label body)
    [ ("idx.basic", {|{"skills":[{"name":"a","files":["SKILL.md"]}]}|});
      ("idx.version", {|{"skills":[{"name":"a","version":"1","files":[]}]}|});
      ("idx.empty", {|{"skills":[]}|});
      ("idx.noskills", {|{}|});
      ("idx.skillsobj", {|{"skills":{}}|});
      ("idx.rootarr", {|[]|});
      ("idx.badjson", {|{|});
      ("idx.trailing", {|{"skills":[]} x|});
      ("idx.versionnull", {|{"skills":[{"name":"a","version":null,"files":[]}]}|});
      ("idx.versionnum", {|{"skills":[{"name":"a","version":1,"files":[]}]}|});
      ("idx.nofiles", {|{"skills":[{"name":"a"}]}|});
      ("idx.noname", {|{"skills":[{"files":[]}]}|});
      ("idx.filenum", {|{"skills":[{"name":"a","files":[1]}]}|});
      ("idx.itemstr", {|{"skills":["a"]}|});
      ("idx.extra", {|{"skills":[{"name":"a","files":[],"x":1}],"y":2}|});
      ("idx.dupname",
       {|{"skills":[{"name":"first","name":"second","files":[]}]}|});
      ("idx.dupskills", {|{"skills":[],"skills":[{"name":"a","files":[]}]}|});
      ("idx.dupversion",
       {|{"skills":[{"name":"a","version":"1","version":2,"files":[]}]}|});
      ("idx.emptyname", {|{"skills":[{"name":"","files":[]}]}|});
      ("idx.comment", "{/*c*/\"skills\":[]}");
      ("idx.unicode", {|{"skills":[{"name":"é","files":["é.md"]}]}|}) ];
  (* fetch_ok retries: counts and timing *)
  let scripted results =
    let calls = ref [] in
    let queue = ref results in
    let fetch ~url ~headers =
      calls := (url, headers) :: !calls;
      match !queue with
      | [] -> None
      | r :: rest ->
          queue := rest;
          r
    in
    (fetch, calls)
  in
  let t0 = Unix.gettimeofday () in
  let fetch, calls = scripted [ Some (500, "e"); Some (404, "e"); Some (200, "ok") ] in
  po "fetch_ok.retry2" (S.fetch_ok fetch ~url:"u" ~headers:[ ("A", "b") ]);
  p "fetch_ok.retry2.calls" (string_of_int (List.length !calls));
  p "fetch_ok.retry2.elapsed_ms"
    (string_of_int (int_of_float ((Unix.gettimeofday () -. t0) *. 1000.0)));
  let fetch, calls = scripted [ None; None; None; Some (200, "late") ] in
  po "fetch_ok.exhaust" (S.fetch_ok fetch ~url:"u" ~headers:[]);
  p "fetch_ok.exhaust.calls" (string_of_int (List.length !calls));
  List.iter
    (fun status ->
      let fetch, calls = scripted [ Some (status, "b") ] in
      po ("fetch_ok.status" ^ string_of_int status)
        (S.fetch_ok fetch ~url:"u" ~headers:[]);
      p ("fetch_ok.status" ^ string_of_int status ^ ".calls")
        (string_of_int (List.length !calls)))
    [ 199; 200; 204; 299; 300 ];
  (* fetch raising propagates *)
  (try
     let fetch ~url:_ ~headers:_ = failwith "boom" in
     ignore (S.fetch_ok fetch ~url:"u" ~headers:[]);
     p "fetch_ok.raise" "no-raise"
   with Failure msg -> p "fetch_ok.raise" ("Failure:" ^ msg));
  (* http_fetch via scripted Http_engine *)
  let http_case label result =
    Http_engine.script := [ result ];
    Http_engine.calls := [];
    (try
       match S.http_fetch ~url:"https://h/x y" ~headers:[ ("A", "b") ] with
       | None -> p label "<none>"
       | Some (status, body) -> p label (string_of_int status ^ ":" ^ body)
     with Invalid_argument msg -> p label ("Invalid_argument:" ^ msg));
    p (label ^ ".call") (String.concat ";" !Http_engine.calls)
  in
  http_case "http.ok"
    (Ok { Http_engine.raw = "HTTP/1.1 200 OK\r\nContent-Type: t\r\n\r\nBODY";
          status = Unix.WEXITED 0 });
  http_case "http.exit3"
    (Ok { Http_engine.raw = "HTTP/1.1 200 OK\r\n\r\nBODY";
          status = Unix.WEXITED 3 });
  http_case "http.signal"
    (Ok { Http_engine.raw = "HTTP/1.1 200 OK\r\n\r\nBODY";
          status = Unix.WSIGNALED 9 });
  http_case "http.error" (Error "spawn failed");
  http_case "http.nohead"
    (Ok { Http_engine.raw = "garbage"; status = Unix.WEXITED 0 });
  http_case "http.100cont"
    (Ok { Http_engine.raw =
            "HTTP/1.1 100 Continue\r\n\r\nHTTP/1.1 404 NF\n\nnf";
          status = Unix.WEXITED 0 });
  http_case "http.connect200"
    (Ok { Http_engine.raw =
            "HTTP/1.1 200 Connection established\r\n\r\nHTTP/1.1 201 C\r\n\r\nmade";
          status = Unix.WEXITED 0 });
  http_case "http.connect201"
    (Ok { Http_engine.raw =
            "HTTP/1.1 201 Connection established\r\n\r\nrest";
          status = Unix.WEXITED 0 });
  http_case "http.100long"
    (Ok { Http_engine.raw =
            "HTTP/1.1 100 Continue\r\n\r\nHTTP/1.1 200 OK\r\nX-A: 1\r\n\r\n"
            ^ String.make 100 'B';
          status = Unix.WEXITED 0 });
  http_case "http.connectlong"
    (Ok { Http_engine.raw =
            "HTTP/1.1 200 Connection established\r\n\r\nHTTP/1.1 201 C\r\n\r\n"
            ^ String.make 100 'C';
          status = Unix.WEXITED 0 });
  http_case "http.badcode"
    (Ok { Http_engine.raw = "HTTP/1.1 abc X\r\n\r\nB"; status = Unix.WEXITED 0 });
  http_case "http.pluscode"
    (Ok { Http_engine.raw = "HTTP/1.1 +200 X\r\n\r\nB"; status = Unix.WEXITED 0 });
  http_case "http.hexcode"
    (Ok { Http_engine.raw = "HTTP/1.1 0xc8 X\r\n\r\nB"; status = Unix.WEXITED 0 });
  (* FS helpers *)
  pb "exists.missing" (S.exists (root ^ "/nope"));
  write (root ^ "/a/b.txt") "hello";
  pb "exists.file" (S.exists (root ^ "/a/b.txt"));
  pb "exists.dir" (S.exists (root ^ "/a"));
  po "read.ok" (S.read_file_opt (root ^ "/a/b.txt"));
  po "read.missing" (S.read_file_opt (root ^ "/nope"));
  po "read.dir" (S.read_file_opt (root ^ "/a"));
  S.write_file (root ^ "/x/y/z.txt") "deep";
  po "write.deep" (S.read_file_opt (root ^ "/x/y/z.txt"));
  S.write_file (root ^ "/x/y/z.txt") "over";
  po "write.over" (S.read_file_opt (root ^ "/x/y/z.txt"));
  (try
     S.write_file (root ^ "/a/b.txt/sub") "x";
     p "write.underfile" "no-raise"
   with
   | Sys_error msg -> p "write.underfile" ("Sys_error:" ^ msg)
   | Unix.Unix_error (e, _, _) ->
       p "write.underfile" ("Unix:" ^ Unix.error_message e));
  Unix.symlink (root ^ "/a/b.txt") (root ^ "/link.txt");
  Unix.symlink (root ^ "/a") (root ^ "/linkdir");
  S.remove_tree (root ^ "/link.txt");
  pb "remove.linkfile.target" (S.exists (root ^ "/a/b.txt"));
  S.remove_tree (root ^ "/linkdir");
  pb "remove.linkdir.target" (S.exists (root ^ "/a/b.txt"));
  S.remove_tree (root ^ "/missing");
  S.remove_tree (root ^ "/x");
  pb "remove.tree" (S.exists (root ^ "/x"));
  (* log_error appends under HOME data log *)
  S.log_error "first";
  S.log_error "second";
  let logpath = root ^ "/home/.local/share/opencode/log/opencode.log" in
  po "log.content" (S.read_file_opt logpath);
  (* pull scenarios *)
  let pull_case label ~cache ~index ~files url =
    rm cache;
    let calls = ref [] in
    let fetch ~url ~headers =
      calls := url :: !calls;
      if Filename.basename url = "index.json" then index
      else
        match List.assoc_opt url files with
        | Some result -> result
        | None -> Some (404, "nf")
    in
    let dirs = S.pull ~fetch ~cache url in
    p label
      ("dirs=["
      ^ String.concat "," (List.map (fun d ->
            if String.length d > String.length cache
               && String.sub d 0 (String.length cache) = cache
            then String.sub d (String.length cache) (String.length d - String.length cache)
            else d) dirs)
      ^ "] calls=[" ^ String.concat "," (List.rev !calls) ^ "] tree="
      ^ tree cache)
  in
  let base = "https://Example.com/skills" in
  let idx skills = Some (200, "{\"skills\":[" ^ skills ^ "]}") in
  pull_case "pull.basic" ~cache:(root ^ "/c1")
    ~index:(idx {|{"name":"foo","files":["SKILL.md","ref/a.txt"]}|})
    ~files:[ ("https://Example.com/skills/foo/SKILL.md", Some (200, "FOO"));
             ("https://Example.com/skills/foo/ref/a.txt", Some (200, "A")) ]
    base;
  pull_case "pull.trailing" ~cache:(root ^ "/c2")
    ~index:(idx {|{"name":"foo","files":["foo.md"]}|})
    ~files:[ ("https://Example.com/skills/foo/foo.md", Some (200, "FOO")) ]
    (base ^ "/");
  pull_case "pull.indexfail" ~cache:(root ^ "/c3") ~index:(Some (500, "e"))
    ~files:[] base;
  pull_case "pull.indexbad" ~cache:(root ^ "/c4") ~index:(Some (200, "nope"))
    ~files:[] base;
  pull_case "pull.badorigin" ~cache:(root ^ "/c5") ~index:(idx "") ~files:[]
    "notaurl";
  pull_case "pull.emptyurl" ~cache:(root ^ "/c6") ~index:(idx "") ~files:[] "";
  pull_case "pull.unsafe-name" ~cache:(root ^ "/c7")
    ~index:(idx {|{"name":"../evil","files":["SKILL.md"]}|}) ~files:[] base;
  pull_case "pull.no-manifest" ~cache:(root ^ "/c8")
    ~index:(idx {|{"name":"foo","files":["a.txt"]}|}) ~files:[] base;
  pull_case "pull.unsafe-file" ~cache:(root ^ "/c9")
    ~index:(idx {|{"name":"foo","files":["SKILL.md","../evil"]}|}) ~files:[]
    base;
  pull_case "pull.cross-origin" ~cache:(root ^ "/c10")
    ~index:(idx {|{"name":"foo","files":["SKILL.md","//evil.com/x"]}|})
    ~files:[] base;
  pull_case "pull.abs-file" ~cache:(root ^ "/c11")
    ~index:(idx {|{"name":"foo","files":["SKILL.md","https://evil.com/x"]}|})
    ~files:[] base;
  pull_case "pull.pct-file" ~cache:(root ^ "/c12")
    ~index:(idx {|{"name":"foo","files":["SKILL.md","%2e%2e/evil"]}|})
    ~files:[] base;
  pull_case "pull.pct-ok" ~cache:(root ^ "/c13")
    ~index:(idx {|{"name":"foo","files":["SKILL.md","a%20b.txt"]}|})
    ~files:[ ("https://Example.com/skills/foo/SKILL.md", Some (200, "FOO"));
             ("https://Example.com/skills/foo/a%20b.txt", Some (200, "SP")) ]
    base;
  pull_case "pull.manifest-fail" ~cache:(root ^ "/c14")
    ~index:(idx {|{"name":"foo","files":["SKILL.md","a.txt"]}|})
    ~files:[ ("https://Example.com/skills/foo/a.txt", Some (200, "A")) ] base;
  pull_case "pull.partial-fail" ~cache:(root ^ "/c15")
    ~index:(idx {|{"name":"foo","files":["SKILL.md","a.txt"]}|})
    ~files:[ ("https://Example.com/skills/foo/SKILL.md", Some (200, "FOO")) ]
    base;
  pull_case "pull.name-space" ~cache:(root ^ "/c16")
    ~index:(idx {|{"name":"my skill","files":["SKILL.md"]}|})
    ~files:[ ("https://Example.com/skills/my%20skill/SKILL.md",
              Some (200, "FOO")) ]
    base;
  pull_case "pull.dup-files" ~cache:(root ^ "/c17")
    ~index:(idx {|{"name":"foo","files":["SKILL.md","SKILL.md"]}|})
    ~files:[ ("https://Example.com/skills/foo/SKILL.md", Some (200, "FOO")) ]
    base;
  pull_case "pull.two-skills" ~cache:(root ^ "/c18")
    ~index:(idx
      ({|{"name":"foo","files":["SKILL.md"]},|} ^
       {|{"name":"bar","files":["bar.md"]}|}))
    ~files:[ ("https://Example.com/skills/foo/SKILL.md", Some (200, "FOO"));
             ("https://Example.com/skills/bar/bar.md", Some (200, "BAR")) ]
    base;
  (* versioned: first pull, then same version (fill missing only),
     then changed version success, then changed version failure *)
  let cache = root ^ "/c19" in
  let versioned label version files =
    pull_case label ~cache
      ~index:(idx ("{\"name\":\"foo\",\"version\":\"" ^ version
                   ^ "\",\"files\":[\"SKILL.md\",\"a.txt\"]}"))
      ~files base
  in
  (* pull_case rm's cache; do versioned manually instead *)
  let vpull label version files =
    let calls = ref [] in
    let fetch ~url ~headers:_ =
      calls := url :: !calls;
      if Filename.basename url = "index.json" then
        idx ("{\"name\":\"foo\",\"version\":\"" ^ version
             ^ "\",\"files\":[\"SKILL.md\",\"a.txt\"]}")
      else
        match List.assoc_opt url files with
        | Some r -> r
        | None -> Some (404, "nf")
    in
    let dirs = S.pull ~fetch ~cache base in
    p label
      ("ndirs=" ^ string_of_int (List.length dirs) ^ " calls=["
      ^ String.concat "," (List.rev !calls) ^ "] tree=" ^ tree cache)
  in
  ignore versioned;
  rm cache;
  vpull "ver.first" "1"
    [ ("https://Example.com/skills/foo/SKILL.md", Some (200, "V1"));
      ("https://Example.com/skills/foo/a.txt", Some (200, "A1")) ];
  (* delete a.txt, same version: refilled, SKILL.md not refreshed *)
  let src_root =
    cache ^ "/skills/" ^ S.sha1_hex "https://Example.com/skills/"
  in
  Unix.unlink (src_root ^ "/foo/a.txt");
  write (src_root ^ "/foo/stale.txt") "STALE";
  vpull "ver.same" "1"
    [ ("https://Example.com/skills/foo/SKILL.md", Some (200, "V1NEW"));
      ("https://Example.com/skills/foo/a.txt", Some (200, "A1NEW")) ];
  vpull "ver.change" "2"
    [ ("https://Example.com/skills/foo/SKILL.md", Some (200, "V2"));
      ("https://Example.com/skills/foo/a.txt", Some (200, "A2")) ];
  vpull "ver.change-fail" "3"
    [ ("https://Example.com/skills/foo/SKILL.md", Some (200, "V3")) ];
  vpull "ver.change-manifest-only" "3"
    [ ("https://Example.com/skills/foo/SKILL.md", Some (200, "V3"));
      ("https://Example.com/skills/foo/a.txt", Some (200, "A3")) ];
  (* no version after versioned: in-place fill, version file stays *)
  let calls = ref [] in
  let fetch ~url ~headers:_ =
    calls := url :: !calls;
    if Filename.basename url = "index.json" then
      idx {|{"name":"foo","files":["SKILL.md","a.txt","b.txt"]}|}
    else Some (200, "B")
  in
  let dirs = S.pull ~fetch ~cache base in
  p "ver.dropped"
    ("ndirs=" ^ string_of_int (List.length dirs) ^ " calls=["
    ^ String.concat "," (List.rev !calls) ^ "] tree=" ^ tree cache);
  (* version file present but root manifest missing, version change
     with download ok: staging swap creates root *)
  (* pull_memoized: uses default http_fetch + default cache *)
  Http_engine.script :=
    [ Ok { Http_engine.raw =
             "HTTP/1.1 200 OK\r\n\r\n{\"skills\":[{\"name\":\"memo\",\"files\":[\"SKILL.md\"]}]}";
           status = Unix.WEXITED 0 };
      Ok { Http_engine.raw = "HTTP/1.1 200 OK\r\n\r\nMEMO";
           status = Unix.WEXITED 0 } ];
  Http_engine.calls := [];
  let d1 = S.pull_memoized "https://memo.example/s" in
  let d2 = S.pull_memoized "https://memo.example/s" in
  p "memo.first" (String.concat "," d1);
  p "memo.second" (String.concat "," d2);
  p "memo.calls" (String.concat ";" !Http_engine.calls);
  (* empty result not memoized: script fails index 3x then succeeds *)
  Http_engine.script :=
    [ Error "x"; Error "x"; Error "x";
      Ok { Http_engine.raw = "HTTP/1.1 200 OK\r\n\r\n{\"skills\":[]}";
           status = Unix.WEXITED 0 } ];
  Http_engine.calls := [];
  let e1 = S.pull_memoized "https://empty.example/s" in
  let e2 = S.pull_memoized "https://empty.example/s" in
  p "memo.empty"
    (string_of_int (List.length e1) ^ "," ^ string_of_int (List.length e2)
    ^ " calls=" ^ string_of_int (List.length !Http_engine.calls));
  po "log.final" (S.read_file_opt logpath)
