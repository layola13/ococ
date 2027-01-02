(* Differential driver, slice 15: x25519 / project_id /
   shell_select / codemode_fetch. Mirrors src/main15.rt
   scenario for scenario. Fixture /tmp/xhj_rattle15_fix is
   built by run_diff15.sh; oracle uses real FS/env, the
   Rattle driver mirrors host closures on the same
   fixture. *)
let p fmt = Printf.printf (fmt ^^ "\n%!")
let hex s =
  let buf = Buffer.create (String.length s * 2) in
  String.iter (fun c -> Printf.bprintf buf "%02x" (Char.code c)) s;
  Buffer.contents buf
let opt = function None -> "None" | Some s -> "Some(" ^ hex s ^ ")"
let fix = "/tmp/xhj_rattle15_fix"

let () =
  (* x25519: RFC vectors + generated cases *)
  let unhex h =
    let b = Bytes.create (String.length h / 2) in
    for i = 0 to Bytes.length b - 1 do
      Bytes.set b i
        (Char.chr (int_of_string ("0x" ^ String.sub h (2 * i) 2)))
    done;
    Bytes.to_string b
  in
  p "x base=%s" (hex X25519.base_point);
  List.iter
    (fun (k, u) ->
      p "x sm %s %s => %s" k u
        (hex (X25519.scalar_mult (unhex k) (unhex u))))
    [
      ( "a546e36bf0527c9d3b16154b82465edd62144c0ac1fc5a18506a2244ba449ac4",
        "e6db6867583030db3594c1a424b15f7c726624ec26b3353b10a903a6d0ab1c4c" );
      ( "4b66e9d4d1b4673c5ad22691957d6af5c11b6421e0ea01d42ca4b3e3e3f2b3e3",
        "e5210f12786811d3f4b7959d0538ae2c31dbe7106fc03c3efc4cd549c715a493" );
      ( "77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a",
        "8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a" );
      (String.make 64 '0', String.make 64 '0');
      (String.make 64 'f', String.make 64 'f');
      ( "0100000000000000000000000000000000000000000000000000000000000000",
        "0900000000000000000000000000000000000000000000000000000000000080" );
      ( "0100000000000000000000000000000000000000000000000000000000000000",
        "edffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f" );
      ( "0100000000000000000000000000000000000000000000000000000000000000",
        "eeffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f" );
    ];
  (* deterministic generated scalars/ucoords, DH symmetry *)
  let gen seed =
    let b = Bytes.create 32 in
    let s = ref seed in
    for i = 0 to 31 do
      s := (!s * 1103515245 + 12345) land 0x7fffffff;
      Bytes.set b i (Char.chr ((!s lsr 16) land 0xff))
    done;
    Bytes.to_string b
  in
  for i = 1 to 12 do
    let a = gen (i * 7919) and b = gen (i * 104729 + 13) in
    let pa = X25519.derive_public_key a in
    let pb = X25519.derive_public_key b in
    p "x gen %d pub_a=%s pub_b=%s shared_eq=%b shared=%s" i (hex pa)
      (hex pb)
      (X25519.scalar_mult a pb = X25519.scalar_mult b pa)
      (hex (X25519.scalar_mult a pb))
  done;
  let try_ f = try hex (f ()) with Invalid_argument m -> "IA:" ^ m in
  p "x err both=%s" (try_ (fun () -> X25519.scalar_mult "a" "b"));
  p "x err u=%s"
    (try_ (fun () -> X25519.scalar_mult (String.make 32 'k') "b"));
  p "x err priv=%s" (try_ (fun () -> X25519.derive_public_key ""));
  p "x err 33=%s"
    (try_ (fun () ->
         X25519.scalar_mult (String.make 33 'k') (String.make 32 'u')));

  (* project_id normalize_remote table *)
  List.iter
    (fun s ->
      p "pi norm %s => %s" (hex s) (opt (Project_id.normalize_remote s)))
    [
      "https://github.com/Owner/Repo.git";
      "https://user:pass@GitHub.COM:8443/a/b.git";
      "git@github.com:Owner/Repo.git";
      "github.com:Owner/Repo";
      "file:///tmp/repo";
      "";
      "   ";
      "no-colon";
      "https://github.com";
      "https://github.com/.git";
      "git@github.com:";
      ":path";
      "@host:path";
      "a@b@c:path";
      "https://github.com//double//slash//";
      "https://github.com/a.git.git";
      "https://github.com/a.GIT";
      "C:\\path\\repo";
      "https://github.com/a/b?query=1";
      "https://@github.com/a";
      "user@host:/abs/path.git";
      "host:~/repo";
      "\t https://github.com/a/b \r\n";
      "https://github.com/a/.git/";
    ];
  (* project_id on fixture *)
  List.iter
    (fun dir ->
      p "pi resolve %s => %s origin=%s gitdir=%s" dir
        (hex (Project_id.resolve dir))
        (opt (Project_id.origin_normalized dir))
        (match Project_id.git_dir_of dir with
         | None -> "None"
         | Some (root, gd) -> hex root ^ "|" ^ hex gd))
    [
      fix ^ "/repo1";
      fix ^ "/repo1/sub/deep";
      fix ^ "/repo2";
      fix ^ "/repo3";
      fix ^ "/repo3/sub";
      fix ^ "/repo4";
      fix ^ "/repo5";
      fix ^ "/repo6";
      fix ^ "/plain";
      fix ^ "/plain/nested";
      fix ^ "/nonexistent-dir";
      fix ^ "/repo1/.git";
      "/";
    ];
  p "pi origin_url repo6=%s"
    (opt (Project_id.origin_url (fix ^ "/repo6/.git")));
  p "pi cached repo2=%s repo5=%s"
    (opt (Project_id.cached_id (fix ^ "/repo2/.git")))
    (opt (Project_id.cached_id (fix ^ "/repo5/.git")));

  (* shell_select *)
  Unix.putenv "PATH" (fix ^ "/bin1:" ^ fix ^ "/bin2");
  List.iter
    (fun f ->
      p "ss name %s => %s compat=%b login=%b ps=%b args=%s" (hex f)
        (hex (Shell_select.name f))
        (Shell_select.compatible f) (Shell_select.login f)
        (Shell_select.ps f)
        (String.concat "," (List.map hex (Shell_select.args f "CMD"))))
    [
      "/bin/bash"; "bash"; "BASH.EXE"; "C:\\bin\\pwsh.exe"; "fish";
      "/usr/bin/nu"; "cmd"; "cmd.exe"; "/bin/zsh"; "powershell";
      "unknown-shell"; ""; "/"; "a/b/"; ".exe"; "x.exe";
      "C:/tools/fish.exe"; "rel\\path\\dash"; "/bin/sh.exe"; "pwsh";
    ];
  p "ss unix_shells=%s"
    (String.concat "," (List.map hex (Shell_select.unix_shells ())));
  p "ss list=%s"
    (String.concat ","
       (List.map
          (fun (it : Shell_select.item) ->
            hex it.path ^ "|" ^ hex it.name ^ "|"
            ^ string_of_bool it.acceptable)
          (Shell_select.list ())));
  List.iter
    (fun (label, bin, file) ->
      p "ss exec %s => %s" label
        (opt (Shell_select.executable ?bin file)))
    [
      ("bash-path", None, "bash");
      ("fish-path", None, "fish");
      ("zsh-bin2", None, "zsh");
      ("missing", None, "no-such-shell-xhj");
      ("abs-sh", None, "/bin/sh");
      ("abs-missing", None, "/nope-xhj/sh");
      ("abs-dir", None, "/tmp");
      ("rel-slash", None, "bin1/bash");
      ("bin-override", Some (fix ^ "/bin2"), "bash");
      ("empty", None, "");
    ];
  List.iter
    (fun (label, shell_env, file, compat) ->
      (match shell_env with
       | Some v -> Unix.putenv "SHELL" v
       | None -> Unix.putenv "SHELL" "");
      p "ss select %s => %s env=%s" label
        (hex
           (Shell_select.select ~compatible_only:compat file))
        (hex (Shell_select.environment ~compatible_only:compat ())))
    [
      ("config-bash", Some "/bin/sh", Some "bash", false);
      ("config-fish-compat", Some "/bin/sh", Some "fish", true);
      ("config-fish", Some "/bin/sh", Some "fish", false);
      ("config-missing", Some "zsh", Some "nope-xhj", false);
      ("none-shell-zsh", Some "zsh", None, false);
      ("none-shell-empty", Some "", None, false);
      ("none-shell-fish-compat", Some "fish", None, true);
      ("none-shell-abs", Some "/bin/sh", None, false);
    ];
  (* resolve cache: first call caches, SHELL change ignored
     until reset or bin changes *)
  Shell_select.resolve_reset ();
  Unix.putenv "SHELL" "bash";
  p "ss resolve1=%s"
    (hex (Shell_select.resolve Shell_select.Config None));
  Unix.putenv "SHELL" "zsh";
  p "ss resolve2-cached=%s"
    (hex (Shell_select.resolve Shell_select.Config None));
  p "ss resolve3-compat=%s"
    (hex (Shell_select.resolve Shell_select.Compat None));
  p "ss resolve4-bin=%s"
    (hex
       (Shell_select.resolve ~bin:(fix ^ "/bin2") Shell_select.Config
          None));
  Shell_select.resolve_reset ();
  p "ss resolve5-after-reset=%s"
    (hex (Shell_select.resolve Shell_select.Config None));
  p "ss resolve6-config=%s"
    (hex (Shell_select.resolve Shell_select.Config (Some "fish")));
  p "ss resolve7-config-compat=%s"
    (hex (Shell_select.resolve Shell_select.Compat (Some "fish")));
  (* service transforms *)
  let updates = ref 0 in
  let svc =
    Shell_select.create ~on_updated:(fun () -> incr updates) ()
  in
  p "ss svc0 shell=%s updates=%d" (opt svc.shell) !updates;
  Shell_select.transform svc (fun set -> set "bash");
  p "ss svc1 shell=%s updates=%d resolve=%s" (opt svc.shell) !updates
    (hex (Shell_select.resolve_service svc Shell_select.Config));
  Shell_select.transform svc (fun set -> set "fish");
  p "ss svc2 shell=%s updates=%d resolve=%s compat=%s" (opt svc.shell)
    !updates
    (hex (Shell_select.resolve_service svc Shell_select.Config))
    (hex (Shell_select.resolve_service svc Shell_select.Compat));
  Shell_select.reload svc;
  p "ss svc3 reload-same updates=%d" !updates;
  p "ss svc list=%s"
    (String.concat ","
       (List.map
          (fun (it : Shell_select.item) -> hex it.path)
          (Shell_select.list_service svc)));
  List.iter
    (fun f ->
      let it = Shell_select.info f in
      p "ss info %s => %s|%s|%b" (hex f) (hex it.path) (hex it.name)
        it.acceptable)
    [ "/bin/bash"; "bash"; "fish"; "/nope-xhj/fish"; "nope-xhj" ];

  (* codemode_fetch *)
  let j s =
    match Json.parse s with Ok v -> v | Error e -> failwith e.Json.message
  in
  List.iter
    (fun s ->
      let args = match j s with Json.Array a -> a | v -> [ v ] in
      let m, u = Codemode_fetch.display args in
      p "cf %s idem=%b display=%s|%s" (hex s)
        (Codemode_fetch.idempotent args) (hex m) (hex u))
    [
      {|["https://x"]|};
      {|["https://x",{"method":"post"}]|};
      {|["https://x",{"method":" head "}]|};
      {|["https://x",{"method":123}]|};
      {|["https://x",{"method":null}]|};
      {|["https://x",null]|};
      {|[]|};
      {|[123]|};
      {|[null,{"method":["a",null,true,{"x":1},[1]]}]|};
      {|[{"a":1},{"method":{"b":2}}]|};
      {|["u",{"method":"delete"},"extra"]|};
      {|[[1,"a",null,false]]|};
      {|["u",{"method":"get","method":"post"}]|};
    ];
  List.iter
    (fun u ->
      p "cf vi %s => %s" (hex u)
        (match Codemode_fetch.validate_initial u with
         | Ok s -> "Ok(" ^ hex s ^ ")"
         | Error e -> "Err(" ^ hex e ^ ")"))
    [
      "https://example.com/a#frag"; "file:///etc/passwd"; "FILE:///x";
      "https://user:pass@example.com/"; "opencode://api"; "no-scheme";
      ":foo"; ""; "mailto:a@b.c";
    ];
  List.iter
    (fun u ->
      p "cf vr %s => %s" (hex u)
        (match Codemode_fetch.validate_redirect ~from:"https://a" u with
         | Ok s -> "Ok(" ^ hex s ^ ")"
         | Error e -> "Err(" ^ hex e ^ ")"))
    [
      "https://example.com/b#frag"; "https://user@example.com/";
      "file:///etc/passwd"; "/relative"; ""; "data:text/plain,hi";
    ];
  List.iter
    (fun (st, m) ->
      let m2, drop = Codemode_fetch.redirected_method ~status:st ~method_:m in
      p "cf rm %d %s => %s drop=%b redir=%b" st m m2 drop
        (Codemode_fetch.is_redirect_status st))
    [
      (301, "POST"); (302, "post"); (303, "HEAD"); (303, "PUT");
      (307, "POST"); (200, "POST");
    ];
  List.iter
    (fun u ->
      p "cf origin %s => %s" (hex u) (hex (Codemode_fetch.origin_of u)))
    [
      "https://User@Example.COM:8443/a/b"; "https://example.com";
      "file:///etc/passwd"; "no-scheme"; "https://a@b@c/d"; ":foo"; "";
    ];
  p "cf enc=%s"
    (hex
       (Codemode_fetch.encode_uri_component "a b/c?d=e&f\xc3\xa9\x01~!*'()"));
  List.iter
    (fun (dir, path, hdrs) ->
      p "cf hdrs %s %s => %s" (hex dir) (hex path)
        (String.concat ","
           (List.map
              (fun (k, v) -> hex k ^ "=" ^ hex v)
              (Codemode_fetch.opencode_headers ~directory:dir ~path hdrs))))
    [
      ("/tmp/a b", "/api", []);
      ("/tmp/a", "/api", [ ("X-Custom", "1"); ("x-custom", "2") ]);
      ("/tmp/a", "/api", [ ("X-OpenCode-Directory", "keep"); ("A", "1") ]);
      ("/tmp/a", "/api?location[directory]=/x", [ ("A", "1") ]);
      ("", "/api", [ ("B", "2"); ("a", "1"); ("B", "3") ]);
    ];
  p "cf consts %d %d %s" Codemode_fetch.timeout_ms
    Codemode_fetch.max_redirects
    (String.concat ","
       (List.map string_of_int Codemode_fetch.redirect_statuses))
