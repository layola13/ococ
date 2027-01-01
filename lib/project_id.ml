(* Project ID resolution for the x-opencode-project header
   (core/src/project.ts): a git checkout is identified by
   sha1("git-remote:<host>/<path>") of its origin remote, else the
   cached id in <git-dir>/opencode, else sha1("directory:<dir>")
   of the resolved directory. Hash.fast is SHA-1 hex. *)

let sha1_hex text =
  let module I = Int32 in
  let ( +: ) = I.add in
  let ( ^: ) = I.logxor in
  let ( &: ) = I.logand in
  let ( |: ) = I.logor in
  let ( ~: ) = I.lognot in
  let rol x n = I.logor (I.shift_left x n) (I.shift_right_logical x (32 - n)) in
  let len = String.length text in
  let bitlen = Int64.mul (Int64.of_int len) 8L in
  let pad_len = (56 - ((len + 1) mod 64) + 64) mod 64 in
  let total = len + 1 + pad_len + 8 in
  let msg = Bytes.make total '\x00' in
  Bytes.blit_string text 0 msg 0 len;
  Bytes.set msg len '\x80';
  for i = 0 to 7 do
    Bytes.set msg (total - 1 - i)
      (Char.chr
         (Int64.to_int (Int64.logand (Int64.shift_right_logical bitlen (8 * i)) 0xffL)))
  done;
  let h =
    [|
      0x67452301l; 0xefcdab89l; 0x98badcfel; 0x10325476l; 0xc3d2e1f0l;
    |]
  in
  let w = Array.make 80 0l in
  for block = 0 to total / 64 - 1 do
    for i = 0 to 15 do
      let o = block * 64 + i * 4 in
      w.(i) <-
        I.logor
          (I.shift_left (I.of_int (Char.code (Bytes.get msg o))) 24)
          (I.logor
             (I.shift_left (I.of_int (Char.code (Bytes.get msg (o + 1)))) 16)
             (I.logor
                (I.shift_left (I.of_int (Char.code (Bytes.get msg (o + 2)))) 8)
                (I.of_int (Char.code (Bytes.get msg (o + 3))))))
    done;
    for i = 16 to 79 do
      w.(i) <- rol (w.(i - 3) ^: w.(i - 8) ^: w.(i - 14) ^: w.(i - 16)) 1
    done;
    let a = ref h.(0) and b = ref h.(1) and c = ref h.(2) in
    let d = ref h.(3) and e = ref h.(4) in
    for i = 0 to 79 do
      let f, k =
        if i < 20 then
          ((!b &: !c) |: (~: !b &: !d), 0x5a827999l)
        else if i < 40 then (!b ^: !c ^: !d, 0x6ed9eba1l)
        else if i < 60 then
          ((!b &: !c) |: (!b &: !d) |: (!c &: !d), 0x8f1bbcdcl)
        else (!b ^: !c ^: !d, 0xca62c1d6l)
      in
      let tmp = rol !a 5 +: f +: !e +: k +: w.(i) in
      e := !d;
      d := !c;
      c := rol !b 30;
      b := !a;
      a := tmp
    done;
    h.(0) <- h.(0) +: !a;
    h.(1) <- h.(1) +: !b;
    h.(2) <- h.(2) +: !c;
    h.(3) <- h.(3) +: !d;
    h.(4) <- h.(4) +: !e
  done;
  let buf = Buffer.create 40 in
  Array.iter (fun x -> Buffer.add_string buf (Printf.sprintf "%08lx" x)) h;
  Buffer.contents buf

let read_file path =
  try
    let ic = open_in_bin path in
    let text = really_input_string ic (in_channel_length ic) in
    close_in ic;
    Some text
  with _ -> None

let trim = String.trim

(* project.ts parseRemote/remoteParts (upstream 2.7, #75880):
   host lowercased; on case-insensitive hosts the pathname is
   lowercased too and a trailing .git is stripped
   case-insensitively, so mixed-case https/ssh/scp spellings of
   one repository share one project ID. Self-hosted path case
   stays significant. [legacy] is the pre-2.7 normalized form
   (path case and .GIT suffix preserved) when it differs, for
   adopting stored rows keyed by the old ID. *)
let case_insensitive_hosts =
  [
    "github.com";
    "gitlab.com";
    "bitbucket.org";
    "dev.azure.com";
    "ssh.dev.azure.com";
    "vs-ssh.visualstudio.com";
  ]

type parsed_remote = {
  normalized : string;
  legacy : string option;
  userless_scp : bool;
}

let remote_parts host name userless_scp =
  let strip_leading_slashes s =
    let rec go i =
      if i < String.length s && s.[i] = '/' then go (i + 1) else i
    in
    let i = go 0 in
    String.sub s i (String.length s - i)
  in
  let strip_trailing_slashes s =
    let rec go i = if i > 0 && s.[i - 1] = '/' then go (i - 1) else i in
    String.sub s 0 (go (String.length s))
  in
  (* name.replace(/^\/+/,"").replace(/\.git\/?$/[i],"")
     .replace(/\/+$/,"") in the original's order. *)
  let clean case_insensitive_dotgit =
    let s = strip_leading_slashes name in
    let s =
      let len = String.length s in
      let core =
        if len > 0 && s.[len - 1] = '/' then String.sub s 0 (len - 1) else s
      in
      let clen = String.length core in
      if clen >= 4 then
        let suffix = String.sub core (clen - 4) 4 in
        let suffix =
          if case_insensitive_dotgit then String.lowercase_ascii suffix
          else suffix
        in
        if suffix = ".git" then String.sub core 0 (clen - 4) else s
      else s
    in
    strip_trailing_slashes s
  in
  let lower_host = String.lowercase_ascii host in
  let case_insensitive = List.mem lower_host case_insensitive_hosts in
  let pathname = clean case_insensitive in
  if host = "" || pathname = "" then None
  else
    let normalized =
      lower_host ^ "/"
      ^ (if case_insensitive then String.lowercase_ascii pathname
         else pathname)
    in
    let legacy = lower_host ^ "/" ^ clean false in
    Some
      {
        normalized;
        legacy = (if legacy <> normalized then Some legacy else None);
        userless_scp;
      }

let parse_remote value =
  let value = trim value in
  if value = "" then None
  else
    let contains_scheme_slashes =
      let rec go i =
        i + 2 < String.length value
        && ((value.[i] = ':' && value.[i + 1] = '/' && value.[i + 2] = '/')
            || go (i + 1))
      in
      go 0
    in
    if contains_scheme_slashes then
      (* URL.parse branch: only a valid scheme parses, file: is
         not a remote, hostname drops userinfo and port. *)
      match String.index_opt value ':' with
      | None -> None
      | Some colon ->
          let scheme = String.sub value 0 colon in
          let scheme_ok =
            String.length scheme > 0
            && (match scheme.[0] with 'a' .. 'z' | 'A' .. 'Z' -> true | _ -> false)
            && String.for_all
                 (function
                   | 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '+' | '-' | '.' ->
                       true
                   | _ -> false)
                 scheme
            && String.length value > colon + 2
            && String.sub value (colon + 1) 2 = "//"
          in
          if not scheme_ok then None
          else if String.lowercase_ascii scheme = "file" then None
          else
            let rest =
              String.sub value (colon + 3) (String.length value - colon - 3)
            in
            let authority_end =
              let rec go i =
                if i >= String.length rest then i
                else
                  match rest.[i] with
                  | '/' | '?' | '#' -> i
                  | _ -> go (i + 1)
              in
              go 0
            in
            let authority = String.sub rest 0 authority_end in
            let path =
              if authority_end < String.length rest && rest.[authority_end] = '/'
              then
                let raw =
                  String.sub rest authority_end
                    (String.length rest - authority_end)
                in
                let rec go i =
                  if i >= String.length raw then i
                  else
                    match raw.[i] with '?' | '#' -> i | _ -> go (i + 1)
                in
                String.sub raw 0 (go 0)
              else ""
            in
            let hostport =
              match String.rindex_opt authority '@' with
              | Some at ->
                  String.sub authority (at + 1)
                    (String.length authority - at - 1)
              | None -> authority
            in
            let host =
              if String.length hostport > 0 && hostport.[0] = '[' then
                match String.index_opt hostport ']' with
                | Some close -> String.sub hostport 1 (close - 1)
                | None -> hostport
              else
                match String.index_opt hostport ':' with
                | Some port -> String.sub hostport 0 port
                | None -> hostport
            in
            remote_parts host path false
    else if
      (String.length value >= 5
       && String.lowercase_ascii (String.sub value 0 5) = "file:")
      || (String.length value >= 3
          && (match value.[0] with 'a' .. 'z' | 'A' .. 'Z' -> true | _ -> false)
          && value.[1] = ':'
          && (value.[2] = '/' || value.[2] = '\\'))
    then None
    else
      (* scp-like [user@]host:path, user optional (#75880: the
         userless form used to misparse as a URL scheme and fall
         back to the root commit). *)
      match String.index_opt value ':' with
      | None -> None
      | Some colon ->
          let head = String.sub value 0 colon in
          let path =
            String.sub value (colon + 1) (String.length value - colon - 1)
          in
          if
            head = "" || path = ""
            || String.contains head '/' || String.contains head '\\'
          then None
          else
            match String.index_opt head '@' with
            | Some at when at > 0 && at < String.length head - 1 ->
                remote_parts
                  (String.sub head (at + 1) (String.length head - at - 1))
                  path false
            | Some _ -> None
            | None -> remote_parts head path true

let normalize_remote value =
  Option.map (fun parsed -> parsed.normalized) (parse_remote value)

let origin_url git_dir =
  match read_file (Filename.concat git_dir "config") with
  | None -> None
  | Some text ->
      let lines = String.split_on_char '\n' text in
      let rec scan in_origin = function
        | [] -> None
        | line :: rest ->
            let line = trim line in
            if String.length line > 0 && line.[0] = '[' then
              scan (line = "[remote \"origin\"]") rest
            else if in_origin then
              match String.index_opt line '=' with
              | Some eq when trim (String.sub line 0 eq) = "url" ->
                  Some
                    (trim
                       (String.sub line (eq + 1)
                          (String.length line - eq - 1)))
              | _ -> scan in_origin rest
            else scan in_origin rest
      in
      scan false lines

let cached_id git_dir =
  match read_file (Filename.concat git_dir "opencode") with
  | None -> None
  | Some text ->
      let value = trim text in
      if value = "" then None else Some value

let rec find_marker directory =
  let git = Filename.concat directory ".git" in
  if Sys.file_exists git then Some (directory, git)
  else
    let parent = Filename.dirname directory in
    if parent = directory then None else find_marker parent

let git_dir_of directory =
  let directory =
    try Unix.realpath directory with _ -> directory
  in
  match find_marker directory with
  | None -> None
  | Some (root, git) ->
      Some
        ( root,
          if Sys.is_directory git then git
          else
            (* worktree/submodule: .git file with gitdir: <path> *)
            match read_file git with
            | Some text -> (
                let text = trim text in
                if String.length text > 8 && String.sub text 0 8 = "gitdir: "
                then
                  let path =
                    trim (String.sub text 8 (String.length text - 8))
                  in
                  if Filename.is_relative path then Filename.concat root path
                  else path
                else git)
            | None -> git )

(* A linked worktree's git dir (<main>/.git/worktrees/<name>)
   carries a commondir file pointing at the main .git; config
   and the cached opencode id live there, not in the per-
   worktree dir (dual-serve par187). *)
let common_git_dir git_dir =
  match read_file (Filename.concat git_dir "commondir") with
  | Some text ->
      let path = trim text in
      if path = "" then git_dir
      else
        let path =
          if Filename.is_relative path then Filename.concat git_dir path
          else path
        in
        (try Unix.realpath path with _ -> path)
  | None -> git_dir

(* Normalized origin remote as host/path (project detection for
   GitLab workflow discovery). *)
let origin_normalized directory =
  match git_dir_of directory with
  | None -> None
  | Some (_root, git_dir) ->
      Option.bind (origin_url (common_git_dir git_dir)) normalize_remote

let root_commit_id root =
  try
    let ic =
      Unix.open_process_in
        (Printf.sprintf
           "GIT_TERMINAL_PROMPT=0 GCM_INTERACTIVE=never git -C %s rev-list --max-parents=0 HEAD </dev/null \
            2>%s"
           (Filename.quote root) Platform.Process.devnull_path)
    in
    let line = try trim (input_line ic) with End_of_file -> "" in
    ignore (Unix.close_process_in ic);
    if String.length line = 40 then Some line else None
  with _ -> None

(* Scratch project (core/project.ts Project.resolve): a
   directory directly under <global.data>/scratch whose basename
   is a uuid4 resolves to scratch-<uuid> before any git or
   directory-hash resolution, with canonical = the directory
   itself, regardless of the no_project flag -- previously
   created scratch sessions must still resolve when it is off.
   Each scratch folder is an independent project key, and
   visibleProject (project/sql.ts) keeps scratch-% rows out of
   project.list. The cheap basename/dirname shape gate runs
   first so ordinary resolves pay no extra realpath. *)
let is_uuid4 text =
  String.length text = 36
  && List.for_all
       (fun i ->
         let c = text.[i] in
         if List.mem i [ 8; 13; 18; 23 ] then c = '-'
         else if i = 14 then c = '4'
         else if i = 19 then List.mem c [ '8'; '9'; 'a'; 'b'; 'A'; 'B' ]
         else
           (c >= '0' && c <= '9')
           || (c >= 'a' && c <= 'f')
           || (c >= 'A' && c <= 'F'))
       (List.init 36 Fun.id)

(* fs.resolve (util/fs-util.ts): path.resolve against the cwd,
   then realpath when it exists, else the lexical resolution. *)
let fs_resolve path =
  let absolute =
    if Filename.is_relative path then Filename.concat (Sys.getcwd ()) path
    else path
  in
  try Unix.realpath absolute
  with _ ->
    let parts =
      List.fold_left
        (fun acc part ->
          match part with
          | "" | "." -> acc
          | ".." -> ( match acc with _ :: rest -> rest | [] -> [])
          | part -> part :: acc)
        [] (String.split_on_char '/' absolute)
    in
    "/" ^ String.concat "/" (List.rev parts)

let scratch_id directory =
  let basename = Filename.basename directory in
  if
    (not (is_uuid4 basename))
    || Filename.basename (Filename.dirname directory) <> "scratch"
  then None
  else
    let resolved = fs_resolve directory in
    let scratch_root =
      Filename.concat
        (fs_resolve (Platform.Paths.current ()).Platform.Paths.data)
        "scratch"
    in
    if Filename.dirname resolved = scratch_root then
      Some ("scratch-" ^ Filename.basename resolved)
    else None

let resolve directory =
  match scratch_id directory with
  | Some id -> id
  | None -> (
      match git_dir_of directory with
      | Some (root, git_dir) ->
          let git_dir = common_git_dir git_dir in
          (match Option.bind (origin_url git_dir) normalize_remote with
           | Some normalized -> sha1_hex ("git-remote:" ^ normalized)
           | None -> (
               match cached_id git_dir with
               | Some id -> id
               | None -> (
                   (* No origin remote: the root commit identifies the
                      checkout (project.ts). *)
                   match root_commit_id root with
                   | Some id -> id
                   | None -> sha1_hex ("directory:" ^ root))))
      | None ->
          (* Non-git: id hashes the canonical directory (symlinks and
             relative segments resolve, dual-serve par146). *)
          sha1_hex
            ("directory:"
            ^ (try Unix.realpath directory with _ -> directory)))

(* Pre-2.7 project IDs this checkout may have stored rows under
   (project.ts legacy adoption, #75880/#77079): the mixed-case
   remote hash when normalization changed the spelling, plus --
   for a userless SCP origin -- the root commit, which is what
   the original fell back to when it misparsed that form. The
   mixed-case hash is kept for userless SCP too: ococ resolved
   that form to the remote hash before 2.7, so its stored rows
   sit there, not under the root commit. Empty when the
   normalized ID is the only ID this checkout ever had. *)
let legacy_cache : (string, string list) Hashtbl.t = Hashtbl.create 16

let legacy_ids directory =
  if scratch_id directory <> None then []
  else
    match git_dir_of directory with
    | None -> []
    | Some (root, git_dir) -> (
      let git_dir = common_git_dir git_dir in
      match Option.bind (origin_url git_dir) parse_remote with
      | None -> []
      | Some parsed ->
          let current = sha1_hex ("git-remote:" ^ parsed.normalized) in
          let mixed =
            Option.map
              (fun legacy -> sha1_hex ("git-remote:" ^ legacy))
              parsed.legacy
          in
          if mixed = None && not parsed.userless_scp then []
          else
            (* The root-commit lookup spawns git; project persist
               calls this on every activation, so cache by the
               git config fingerprint. *)
            let fingerprint =
              let config = Filename.concat git_dir "config" in
              match Unix.stat config with
              | stat ->
                  Printf.sprintf "%s\000%f\000%d" git_dir stat.Unix.st_mtime
                    stat.Unix.st_size
              | exception _ -> git_dir
            in
            match Hashtbl.find_opt legacy_cache fingerprint with
            | Some ids -> ids
            | None ->
                let candidates =
                  (match mixed with Some id -> [ id ] | None -> [])
                  @
                  if parsed.userless_scp then
                    match root_commit_id root with
                    | Some id -> [ id ]
                    | None -> []
                  else []
                in
                let ids =
                  List.filter
                    (fun id -> id <> current && id <> "global")
                    candidates
                  |> List.sort_uniq compare
                in
                Hashtbl.replace legacy_cache fingerprint ids;
                ids)

(* Project root for a location directory (location.get): the git
   checkout root when inside one, else the realpath of the
   directory itself (symlinks resolve into canonical). *)
let root directory =
  if scratch_id directory <> None then fs_resolve directory
  else
    match git_dir_of directory with
    | Some (root, _) -> root
    | None -> (try Unix.realpath directory with _ -> directory)

(* Canonical project directory (location.get project.canonical,
   project row worktree): the main checkout for a linked
   worktree (parent of the common .git), else the checkout
   root / realpath like root (dual-serve par187: a worktree
   location reports directory=<wt> canonical=<main>). *)
let canonical directory =
  if scratch_id directory <> None then fs_resolve directory
  else
    match git_dir_of directory with
    | Some (root, git_dir) ->
        let common = common_git_dir git_dir in
        if common = git_dir then root else Filename.dirname common
    | None -> (try Unix.realpath directory with _ -> directory)
