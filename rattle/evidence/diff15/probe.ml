(* Slice 15 semantic probes against the frozen OCaml oracle:
   x25519 / project_id / shell_select / codemode_fetch. *)
let p fmt = Printf.printf (fmt ^^ "\n%!")
let hex s =
  let buf = Buffer.create (String.length s * 2) in
  String.iter (fun c -> Printf.bprintf buf "%02x" (Char.code c)) s;
  Buffer.contents buf
let opt = function None -> "None" | Some s -> "Some(" ^ hex s ^ ")"

let () =
  (* x25519 RFC 7748 vectors *)
  let unhex h =
    let b = Bytes.create (String.length h / 2) in
    for i = 0 to Bytes.length b - 1 do
      Bytes.set b i
        (Char.chr (int_of_string ("0x" ^ String.sub h (2 * i) 2)))
    done;
    Bytes.to_string b
  in
  p "x base=%s" (hex X25519.base_point);
  p "x rfc1=%s"
    (hex
       (X25519.scalar_mult
          (unhex
             "a546e36bf0527c9d3b16154b82465edd62144c0ac1fc5a18506a2244ba449ac4")
          (unhex
             "e6db6867583030db3594c1a424b15f7c726624ec26b3353b10a903a6d0ab1c4c")));
  p "x rfc2=%s"
    (hex
       (X25519.scalar_mult
          (unhex
             "4b66e9d4d1b4673c5ad22691957d6af5c11b6421e0ea01d42ca4b3e3e3f2b3e3")
          (unhex
             "e5210f12786811d3f4b7959d0538ae2c31dbe7106fc03c3efc4cd549c715a493")));
  p "x alice_pub=%s"
    (hex
       (X25519.derive_public_key
          (unhex
             "77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a")));
  p "x bob_pub=%s"
    (hex
       (X25519.derive_public_key
          (unhex
             "5dab087ebb8a30e263b81a72d31d3c81c4a51c7b3a5a5a5a5a5a5a5a5a5a5a5a")));
  (* zero / small-order u, top bit set u *)
  let zero32 = String.make 32 '\000' in
  let one32 = "\001" ^ String.make 31 '\000' in
  p "x zero_u=%s" (hex (X25519.scalar_mult one32 zero32));
  p "x one_u=%s" (hex (X25519.scalar_mult one32 one32));
  let topbit = Bytes.make 32 '\000' in
  Bytes.set topbit 0 '\009';
  Bytes.set topbit 31 '\128';
  p "x topbit_u=%s"
    (hex (X25519.scalar_mult one32 (Bytes.to_string topbit)));
  p "x base_u=%s" (hex (X25519.scalar_mult one32 X25519.base_point));
  (* length errors: which checked first *)
  let try_ f =
    try hex (f ()) with Invalid_argument m -> "IA:" ^ m
  in
  p "x err both=%s" (try_ (fun () -> X25519.scalar_mult "a" "b"));
  p "x err u=%s" (try_ (fun () -> X25519.scalar_mult zero32 "b"));
  p "x err priv=%s" (try_ (fun () -> X25519.derive_public_key "abc"));
  p "x err 33=%s"
    (try_ (fun () -> X25519.scalar_mult (String.make 33 'k') zero32));

  (* project_id normalize_remote *)
  List.iter
    (fun s -> p "pi norm %s => %s" (hex s) (opt (Project_id.normalize_remote s)))
    [
      "https://github.com/Owner/Repo.git";
      "https://github.com/Owner/Repo/";
      "https://github.com/Owner/Repo.git/";
      "https://user:pass@GitHub.COM:8443/a/b.git";
      "git@github.com:Owner/Repo.git";
      "github.com:Owner/Repo";
      "ssh://git@github.com/Owner/Repo.git";
      "file:///tmp/repo";
      "file://host/path";
      "";
      "   ";
      "no-colon";
      "https://github.com";
      "https://github.com/";
      "https://github.com/.git";
      "https:///path";
      "git@github.com:";
      ":path";
      "@host:path";
      "a@b@c:path";
      "https://github.com//double//slash//";
      "https://github.com/a.git.git";
      "https://github.com/a.GIT";
      "  https://github.com/a/b  ";
      "C:\\path\\repo";
      "https://github.com/a/b?query=1";
      "https://github.com/a/b#frag";
      "git://github.com/a/b";
      "https://github.com:443/a";
      "https://@github.com/a";
      "https://github.com/@a";
      "user@host:/abs/path.git";
      "host:~/repo";
      "https://github.com/a/.git/";
      "https://github.com/.git/b";
    ];
  p "pi sha1 empty=%s" (Project_id.sha1_hex "");

  (* shell_select pure surface (platform=Unix on this host) *)
  p "ss platform=%s"
    (match Shell_select.platform with
     | Shell_select.Unix -> "Unix"
     | Darwin -> "Darwin"
     | Win32 -> "Win32");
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
      "C:/tools/fish.exe"; "rel\\path\\dash"; "/bin/sh.exe";
      "pwsh"; "ksh"; "dash"; "zsh.exe";
    ];
  p "ss unix_shells=%s"
    (String.concat "," (List.map hex (Shell_select.unix_shells ())));
  p "ss gitbash=%s" (opt (Shell_select.gitbash ()));
  p "ss full=%s" (hex (Shell_select.full "/bin/bash"));
  p "ss rooted a=%b b=%b c=%b d=%b"
    (Shell_select.rooted "/bin/bash") (Shell_select.rooted "bash")
    (Shell_select.rooted "C:/x") (Shell_select.rooted "C:x");
  p "ss is_file /bin/sh=%b /nope=%b /tmp=%b"
    (Shell_select.is_file "/bin/sh") (Shell_select.is_file "/nope-xhj")
    (Shell_select.is_file "/tmp");

  (* codemode_fetch *)
  let j s = match Json.parse s with Ok v -> v | Error e -> failwith e.Json.message in
  List.iter
    (fun s ->
      let args = match j s with Json.Array a -> a | v -> [ v ] in
      let m, u = Codemode_fetch.display args in
      p "cf %s idem=%b display=%s|%s" (hex s)
        (Codemode_fetch.idempotent args) (hex m) (hex u))
    [
      {|["https://x"]|};
      {|["https://x",{"method":"post"}]|};
      {|["https://x",{"method":"GET"}]|};
      {|["https://x",{"method":" head "}]|};
      {|["https://x",{"method":123}]|};
      {|["https://x",{"method":null}]|};
      {|["https://x",null]|};
      {|["https://x","str"]|};
      {|[]|};
      {|[123]|};
      {|[null,{"method":["a",null,true,{"x":1},[1]]}]|};
      {|[{"a":1},{"method":{"b":2}}]|};
      {|["u",{"method":"delete"},"extra"]|};
      {|[[1,"a",null,false]]|};
    ];
  List.iter
    (fun u ->
      p "cf vi %s => %s" (hex u)
        (match Codemode_fetch.validate_initial u with
         | Ok s -> "Ok(" ^ hex s ^ ")"
         | Error e -> "Err(" ^ hex e ^ ")"))
    [
      "https://example.com/a#frag"; "file:///etc/passwd"; "FILE:///x";
      "https://user:pass@example.com/"; "https://example.com/@user";
      "opencode://api"; "ftp://host/path"; "no-scheme"; ":foo";
      "https://example.com/a#b#c"; ""; "mailto:a@b.c";
    ];
  List.iter
    (fun u ->
      p "cf vr %s => %s" (hex u)
        (match Codemode_fetch.validate_redirect ~from:"https://a" u with
         | Ok s -> "Ok(" ^ hex s ^ ")"
         | Error e -> "Err(" ^ hex e ^ ")"))
    [
      "https://example.com/b#frag"; "http://example.com/";
      "https://user@example.com/"; "file:///etc/passwd"; "ftp://h/p";
      "/relative"; ""; "HTTPS://EXAMPLE.COM/x"; "data:text/plain,hi";
    ];
  List.iter
    (fun (st, m) ->
      let m2, drop = Codemode_fetch.redirected_method ~status:st ~method_:m in
      p "cf rm %d %s => %s drop=%b redir=%b" st m m2 drop
        (Codemode_fetch.is_redirect_status st))
    [
      (301, "POST"); (301, "GET"); (302, "post"); (303, "POST");
      (303, "HEAD"); (303, "head"); (307, "POST"); (308, "POST");
      (200, "POST"); (303, "PUT");
    ];
  List.iter
    (fun u -> p "cf origin %s => %s" (hex u) (hex (Codemode_fetch.origin_of u)))
    [
      "https://User@Example.COM:8443/a/b"; "https://example.com";
      "https://example.com/"; "file:///etc/passwd"; "no-scheme";
      "https://a@b@c/d"; "opencode://api/path"; ":foo"; "";
      "https://example.com?x=1";
    ];
  p "cf enc=%s"
    (hex
       (Codemode_fetch.encode_uri_component
          "a b/c?d=e&f\xc3\xa9\x01~!*'()"));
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
      ( "/tmp/a", "/api",
        [ ("X-OpenCode-Directory", "keep"); ("A", "1") ] );
      ("/tmp/a", "/api?location[directory]=/x", [ ("A", "1") ]);
      ("/tmp/a", "/api?xlocation[directory]=", []);
      ("", "/api", [ ("B", "2"); ("a", "1"); ("B", "3") ]);
    ];
  p "cf consts %d %d %s" Codemode_fetch.timeout_ms
    Codemode_fetch.max_redirects
    (String.concat "," (List.map string_of_int Codemode_fetch.redirect_statuses))
