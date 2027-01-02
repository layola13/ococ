let repo_show label = function
  | None -> Printf.printf "%s None\n" label
  | Some (r : Repository.reference) ->
      Printf.printf "%s host=%s path=%s seg=%s repo=%s remote=%s label=%s proto=%s remote?=%b file?=%b id=%s\n"
        label (hex r.host) (hex r.path)
        (String.concat "," (List.map hex r.segments))
        (hex r.repo) (hex r.remote) (hex r.label)
        (match r.protocol with None -> "-" | Some s -> hex s)
        (Repository.is_remote r) (Repository.is_file r)
        (hex (Repository.cache_identity r))

let repo_run () =
  Unix.putenv "OPENCODE_REPO_CLONE_GITHUB_BASE_URL" "";
  let inputs =
    [ ""; "   "; "owner/repo"; "owner/repo.git"; " owner / repo ";
      "github:owner/repo"; "github:owner"; "github:a/b/c";
      "github:ow ner/repo"; "github:owner/re po"; "git+owner/repo";
      "owner/repo#frag"; "owner/repo/"; "owner/repo///"; "owner";
      "a/b/c"; "github.com/owner/repo"; "example.com/a/b/c";
      "localhost/a/b"; "example.com:8080/a/b"; "-bad.com/a/b";
      "exa mple.com/a/b"; "example.com/../b"; "example.com/./b";
      "example.com/a:b"; "example.com/a\\b"; "EXAMPLE.COM/Owner/Repo";
      "git@github.com:owner/repo.git"; "git@example.com:a/b/c";
      "example.com:a/b"; "user@host.xz:path/to/repo.git/";
      "a/b:c/d"; ":a/b"; "host:"; "ho st:a/b"; "@host:a/b";
      "https://github.com/owner/repo"; "https://github.com/owner/repo.git";
      "https://example.com/a/b"; "http://user:pass@example.com/a/b.git";
      "ssh://git@example.com/a/b"; "git://example.com/a/b";
      "https://EXAMPLE.com/A/B"; "https://example.com";
      "https://example.com/"; "https://example.com/a";
      "https://exa%6dple.com/a%20b/c%2Fd"; "https://example.com/%2e%2e/b";
      "file:///tmp/repo"; "file://host/tmp/repo"; "file:relative/path";
      "file:/"; "file://"; "file:///C:/repos/x.git";
      "file:///tmp/a%20b/c%5Cd"; "FILE:///tmp/repo";
      "ftp://example.com/a/b"; "https://github.com/owner/repo#x";
      "git+https://example.com/a/b"; "owner/repo.git.git";
      ".git"; "a/.git"; "github:.git/x"; "github:x/.git";
      "https://github.com/a/b/c"; "https://github.com/a";
      "owner//repo"; "//owner/repo"; "owner/repo/.git" ]
  in
  List.iteri
    (fun i input ->
      repo_show (Printf.sprintf "parse%d" i) (Repository.parse input))
    inputs;
  (* github base env variants *)
  List.iteri
    (fun i base ->
      Unix.putenv "OPENCODE_REPO_CLONE_GITHUB_BASE_URL" base;
      repo_show (Printf.sprintf "ghbase%d" i)
        (Repository.parse "owner/repo");
      repo_show (Printf.sprintf "ghbase-url%d" i)
        (Repository.parse "https://github.com/owner/repo"))
    [ "https://mirror.example/gh"; "https://mirror.example/gh/"; "x" ];
  Unix.putenv "OPENCODE_REPO_CLONE_GITHUB_BASE_URL" "";
  (* parse_remote errors *)
  List.iteri
    (fun i input ->
      match
        (try Ok (Repository.parse_remote input)
         with
         | Repository.Invalid_reference (a, b) ->
             Error ("invalid", a, b)
         | Repository.Unsupported_local (a, b) ->
             Error ("local", a, b))
      with
      | Ok r -> repo_show (Printf.sprintf "remote%d" i) (Some r)
      | Error (kind, a, b) ->
          Printf.printf "remote%d %s %s %s\n" i kind (hex a) (hex b))
    [ "owner/repo"; "file:///tmp/x"; "nope"; ""; "a/b/c" ];
  (* validate_branch *)
  List.iteri
    (fun i branch ->
      match
        (try
           Repository.validate_branch branch;
           Ok ()
         with Repository.Invalid_branch (a, b) -> Error (a, b))
      with
      | Ok () -> Printf.printf "branch%d ok\n" i
      | Error (a, b) ->
          Printf.printf "branch%d err %s %s\n" i (hex a) (hex b))
    [ "main"; "feature/x-1.2_y"; ""; "-x"; "a..b"; "a b"; "a:b";
      "a\\b"; "a~b"; "."; ".."; "a."; "/a"; "a/"; "a//b";
      "caf\xc3\xa9"; "a\x7fb" ];
  (* encode_uri_component: all bytes *)
  let all_bytes = String.init 256 Char.chr in
  p "encode-all" (Repository.encode_uri_component all_bytes);
  (* cache_path *)
  let refs =
    [ Repository.parse "owner/repo";
      Repository.parse "example.com:8080/a/b";
      Repository.parse "file:///tmp/repo" ]
  in
  List.iteri
    (fun i r ->
      match r with
      | None -> Printf.printf "cache%d None\n" i
      | Some r ->
          List.iteri
            (fun j branch ->
              p
                (Printf.sprintf "cache%d-%d" i j)
                (Repository.cache_path "/repos" r ?branch ()))
            [ None; Some ""; Some "main"; Some "feature/x y" ];
          p (Printf.sprintf "cache%d-root" i)
            (Repository.cache_path "" r ());
          p (Printf.sprintf "cache%d-slash" i)
            (Repository.cache_path "/repos/" r ()))
    refs;
  (* same *)
  let a = Repository.parse "owner/repo" in
  let b = Repository.parse "https://github.com/owner/repo.git" in
  let c = Repository.parse "owner/other" in
  let d = Repository.parse "example.com/owner/repo" in
  Printf.printf "same %b %b %b\n"
    (match (a, b) with Some x, Some y -> Repository.same x y | _ -> false)
    (match (a, c) with Some x, Some y -> Repository.same x y | _ -> false)
    (match (a, d) with Some x, Some y -> Repository.same x y | _ -> false)
