(* repomap plugin core (user 2027-01-02: reference
   Twigpine/openclaude, make a plugin of what is worth it).
   Idea-level reference only: that repo is Claude Code
   derived (proprietary base, MIT only for contributors'
   modifications), so nothing is copied; this is an
   independent OCaml implementation of the repo-map idea:
   enumerate source files, extract definition signatures,
   build a cross-file reference graph weighted by IDF,
   rank files by PageRank, render the top of the ranking
   inside a token budget.

   Deliberate difference from the reference: NO automatic
   injection into the system context. ococ free models
   must never have their system prompt shape changed
   (gateway returns 429), so the map reaches the model
   only when the model calls the [repomap] tool or the
   user exports/copies it from the /repomap panel.

   Signatures are line-extracted (no tree-sitter): a
   definition-shaped line inside a comment or string can
   appear. Results say "signatures only" and the model
   still reads bodies with the normal tools. *)

(* ---------- small helpers ---------- *)

let starts_with prefix s =
  String.length s >= String.length prefix
  && String.sub s 0 (String.length prefix) = prefix

let ends_with suffix s =
  String.length s >= String.length suffix
  && String.sub s (String.length s - String.length suffix)
       (String.length suffix)
     = suffix

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let lower = String.lowercase_ascii

let fields_of = function Json.Object fields -> fields | _ -> []
let get name json = List.assoc_opt name (fields_of json)

let get_string name json =
  match get name json with Some (Json.String s) -> Some s | _ -> None

let get_bool name json =
  match get name json with Some (Json.Bool b) -> Some b | _ -> None

let get_int name json =
  match get name json with
  | Some value -> Json.as_int value
  | None -> None

let mkdir_p dir =
  let rec go path =
    if
      path <> "" && path <> "/" && path <> "."
      && not (Sys.file_exists path)
    then begin
      go (Filename.dirname path);
      try Unix.mkdir path 0o755 with Unix.Unix_error _ -> ()
    end
  in
  go dir

let read_file_capped path cap =
  try
    let ic = open_in_bin path in
    Fun.protect
      ~finally:(fun () -> close_in_noerr ic)
      (fun () ->
        let buf = Buffer.create 8192 in
        let chunk = Bytes.create 8192 in
        let rec loop () =
          if Buffer.length buf < cap then begin
            let want = min 8192 (cap - Buffer.length buf) in
            let got = input ic chunk 0 want in
            if got > 0 then begin
              Buffer.add_subbytes buf chunk 0 got;
              loop ()
            end
          end
        in
        loop ();
        Some (Buffer.contents buf))
  with Sys_error _ | Unix.Unix_error _ -> None

let write_file_atomic path text =
  try
    mkdir_p (Filename.dirname path);
    let tmp, oc =
      Filename.open_temp_file ~mode:[ Open_wronly ]
        ~temp_dir:(Filename.dirname path) ".repomap-" ".tmp"
    in
    Fun.protect
      ~finally:(fun () ->
        (try close_out oc with Sys_error _ -> ());
        try Sys.remove tmp with Sys_error _ -> ())
      (fun () ->
        output_string oc text;
        close_out oc;
        Unix.rename tmp path);
    Ok ()
  with
  | Sys_error message -> Error (path ^ ": " ^ message)
  | Unix.Unix_error (err, _, _) ->
      Error (path ^ ": " ^ Unix.error_message err)

(* ---------- config / i18n ---------- *)

let config_dir () =
  match Sys.getenv_opt "OPENCODE_CONFIG_DIR" with
  | Some dir when dir <> "" -> dir
  | _ -> (
      match Sys.getenv_opt "XDG_CONFIG_HOME" with
      | Some dir when dir <> "" -> Filename.concat dir "opencode"
      | _ -> (
          match Sys.getenv_opt "HOME" with
          | Some home ->
              Filename.concat
                (Filename.concat home ".config")
                "opencode"
          | None -> ".config/opencode"))

type config = { enabled : bool; tokens : int }

let default_config = { enabled = true; tokens = 2048 }
let valid_tokens n = n >= 256 && n <= 16384

let config_path () =
  match Sys.getenv_opt "REPOMAP_CONFIG" with
  | Some path when path <> "" -> path
  | _ -> Filename.concat (config_dir ()) "repomap.json"

let load_config () =
  match read_file_capped (config_path ()) 65536 with
  | None -> default_config
  | Some text -> (
      match Json.parse text with
      | Ok (Json.Object _ as json) ->
          {
            enabled =
              Option.value (get_bool "enabled" json) ~default:true;
            tokens =
              (match get_int "tokens" json with
               | Some n when valid_tokens n -> n
               | _ -> default_config.tokens);
          }
      | _ -> default_config)

let save_config cfg =
  write_file_atomic (config_path ())
    (Json.to_string_pretty
       (Json.Object
          [
            ("enabled", Json.Bool cfg.enabled);
            ("tokens", Json.Number (string_of_int cfg.tokens));
          ])
    ^ "\n")

let config_cache : (string * int * float * int * config) option ref =
  ref None

let load_config_cached () =
  let path = config_path () in
  let ino, mtime, size =
    try
      let stat = Unix.stat path in
      (stat.Unix.st_ino, stat.Unix.st_mtime, stat.Unix.st_size)
    with Unix.Unix_error _ -> (0, 0.0, -1)
  in
  match !config_cache with
  | Some (seen, seen_ino, seen_mtime, seen_size, cfg)
    when seen = path && seen_ino = ino && seen_mtime = mtime
         && seen_size = size ->
      cfg
  | _ ->
      let cfg = load_config () in
      config_cache := Some (path, ino, mtime, size, cfg);
      cfg

(* Panel language follows the cxu-lang choice
   (OPENCODE_LOCALE override, else cxu-lang.json locale);
   en/zh/zh-TW/ja tables, everything else falls back en. *)
let locale () =
  let raw =
    match Sys.getenv_opt "OPENCODE_LOCALE" with
    | Some value when String.trim value <> "" -> Some value
    | _ -> (
        match
          read_file_capped
            (Filename.concat (config_dir ()) "cxu-lang.json")
            65536
        with
        | Some text -> (
            match Json.parse text with
            | Ok json -> get_string "locale" json
            | _ -> None)
        | None -> None)
  in
  match Option.map (fun s -> lower (String.trim s)) raw with
  | Some ("zh" | "zh-cn" | "zh-hans" | "cn") -> "zh"
  | Some ("zh-tw" | "zh-hant" | "zh-hk" | "tc") -> "zh-TW"
  | Some code when starts_with "ja" code -> "ja"
  | _ -> "en"

let strings =
  [
    ( "en",
      [
        ("title", "repomap — ranked repo map");
        ("building", "building repo map…");
        ("export", "Export .repomap.md");
        ("copy", "Copy map to clipboard");
        ("tokens", "Token budget");
        ("focus", "Focus path…");
        ("focusSymbols", "Focus symbol…");
        ("stats", "Cache / build stats");
        ("invalidate", "Invalidate cache & rebuild");
        ("on", "repomap: on");
        ("off", "repomap: off");
        ("back", "Back");
        ("signatures", "signatures");
        ("rank", "rank");
        ("exported", "exported");
        ("copied", "map copied");
        ("noClipboard", "no clipboard tool (wl-copy/xclip/xsel/pbcopy/clip.exe)");
        ("disabled", "repomap is off — /repomap on to enable");
        ("meaning", "Ranked repo map is on (PageRank over definitions/references)");
      ] );
    ( "zh",
      [
        ("title", "repomap — 仓库重要性地图");
        ("building", "正在生成仓库地图…");
        ("export", "导出 .repomap.md");
        ("copy", "复制地图到剪贴板");
        ("tokens", "Token 预算");
        ("focus", "聚焦路径…");
        ("focusSymbols", "聚焦符号…");
        ("stats", "缓存/构建统计");
        ("invalidate", "清缓存并重建");
        ("on", "repomap: 开");
        ("off", "repomap: 关");
        ("back", "返回");
        ("signatures", "个签名");
        ("rank", "排名分");
        ("exported", "已导出");
        ("copied", "地图已复制");
        ("noClipboard", "没有剪贴板工具 (wl-copy/xclip/xsel/pbcopy/clip.exe)");
        ("disabled", "repomap 已关闭 — /repomap on 开启");
        ("meaning", "仓库重要性地图已开（定义/引用 PageRank 排名）");
      ] );
    ( "zh-TW",
      [
        ("title", "repomap — 倉庫重要性地圖");
        ("building", "正在產生倉庫地圖…");
        ("export", "匯出 .repomap.md");
        ("copy", "複製地圖到剪貼簿");
        ("tokens", "Token 預算");
        ("focus", "聚焦路徑…");
        ("focusSymbols", "聚焦符號…");
        ("stats", "快取/建置統計");
        ("invalidate", "清快取並重建");
        ("on", "repomap: 開");
        ("off", "repomap: 關");
        ("back", "返回");
        ("signatures", "個簽名");
        ("rank", "排名分");
        ("exported", "已匯出");
        ("copied", "地圖已複製");
        ("noClipboard", "沒有剪貼簿工具 (wl-copy/xclip/xsel/pbcopy/clip.exe)");
        ("disabled", "repomap 已關閉 — /repomap on 開啟");
        ("meaning", "倉庫重要性地圖已開（定義/引用 PageRank 排名）");
      ] );
    ( "ja",
      [
        ("title", "repomap — リポジトリ重要度マップ");
        ("building", "リポジトリマップを構築中…");
        ("export", ".repomap.md を書き出す");
        ("copy", "マップをクリップボードへ");
        ("tokens", "トークン予算");
        ("focus", "パスにフォーカス…");
        ("focusSymbols", "シンボルにフォーカス…");
        ("stats", "キャッシュ/ビルド統計");
        ("invalidate", "キャッシュ破棄して再構築");
        ("on", "repomap: オン");
        ("off", "repomap: オフ");
        ("back", "戻る");
        ("signatures", "シグネチャ");
        ("rank", "ランク");
        ("exported", "書き出し完了");
        ("copied", "マップをコピーしました");
        ("noClipboard", "クリップボードツールがありません (wl-copy/xclip/xsel/pbcopy/clip.exe)");
        ("disabled", "repomap はオフです — /repomap on で有効化");
        ("meaning", "リポジトリ重要度マップがオン（定義/参照の PageRank）");
      ] );
  ]

let t key =
  let table code =
    Option.value (List.assoc_opt code strings) ~default:[]
  in
  match List.assoc_opt key (table (locale ())) with
  | Some text -> text
  | None -> (
      match List.assoc_opt key (table "en") with
      | Some text -> text
      | None -> key)

(* ---------- options / argument parsing ---------- *)

type options = {
  tokens : int option;
  focus : string list;
  focus_symbols : string list;
  stats : bool;
  invalidate : bool;
}

let default_options =
  {
    tokens = None;
    focus = [];
    focus_symbols = [];
    stats = false;
    invalidate = false;
  }

let usage =
  "usage: /repomap [--tokens <256-16384>] [--focus <path>]... \
   [--focus-symbols <name>]... [--stats] [--invalidate] | \
   on|off|status"

let split_words text =
  String.split_on_char ' ' text
  |> List.concat_map (String.split_on_char '\t')
  |> List.map String.trim
  |> List.filter (fun word -> word <> "")

let parse_args text =
  let words = split_words text in
  let rec go opts = function
    | [] -> Ok opts
    | "--stats" :: rest -> go { opts with stats = true } rest
    | "--invalidate" :: rest ->
        go { opts with invalidate = true } rest
    | "--tokens" :: value :: rest -> tokens opts value rest
    | [ "--tokens" ] -> Error ("--tokens needs a value\n" ^ usage)
    | "--focus" :: value :: rest ->
        go { opts with focus = opts.focus @ [ value ] } rest
    | [ "--focus" ] -> Error ("--focus needs a value\n" ^ usage)
    | "--focus-symbols" :: value :: rest ->
        go
          { opts with focus_symbols = opts.focus_symbols @ [ value ] }
          rest
    | [ "--focus-symbols" ] ->
        Error ("--focus-symbols needs a value\n" ^ usage)
    | word :: rest when starts_with "--tokens=" word ->
        tokens opts
          (String.sub word 9 (String.length word - 9))
          rest
    | word :: rest when starts_with "--focus-symbols=" word ->
        go
          {
            opts with
            focus_symbols =
              opts.focus_symbols
              @ [ String.sub word 16 (String.length word - 16) ];
          }
          rest
    | word :: rest when starts_with "--focus=" word ->
        go
          {
            opts with
            focus =
              opts.focus
              @ [ String.sub word 8 (String.length word - 8) ];
          }
          rest
    | word :: _ ->
        Error ("unknown argument '" ^ word ^ "'\n" ^ usage)
  and tokens opts value rest =
    match int_of_string_opt value with
    | Some n when valid_tokens n ->
        go { opts with tokens = Some n } rest
    | _ ->
        Error
          (Printf.sprintf
             "--tokens expects a whole number between 256 and \
              16384 (got %S)\n%s"
             value usage)
  in
  go default_options words

(* ---------- file enumeration ---------- *)

let supported_extensions =
  [
    ".ml"; ".mli"; ".ts"; ".tsx"; ".js"; ".jsx"; ".mjs"; ".cjs";
    ".py"; ".go"; ".rs"; ".java"; ".c"; ".h"; ".cc"; ".cpp";
    ".cxx"; ".hh"; ".hpp"; ".hxx"; ".rb"; ".php"; ".swift"; ".kt";
    ".kts"; ".scala"; ".hs"; ".lua"; ".sh"; ".bash"; ".zsh";
  ]

let supported path =
  let name = lower (Filename.basename path) in
  List.exists (fun ext -> ends_with ext name) supported_extensions

let max_files = 6000
let max_file_bytes = 512 * 1024

let run_capture argv =
  try
    let ic = Unix.open_process_args_in argv.(0) argv in
    let buf = Buffer.create 8192 in
    (try
       while true do
         Buffer.add_channel buf ic 8192
       done
     with End_of_file -> ());
    match Unix.close_process_in ic with
    | Unix.WEXITED 0 -> Some (Buffer.contents buf)
    | _ -> None
  with Unix.Unix_error _ | Sys_error _ -> None

let git_root dir =
  match
    run_capture
      [| "git"; "-C"; dir; "rev-parse"; "--show-toplevel" |]
  with
  | Some text ->
      let root = String.trim text in
      if root <> "" && Sys.file_exists root then Some root else None
  | None -> None

let resolve_root ?root () =
  let base =
    match root with
    | Some dir when String.trim dir <> "" -> String.trim dir
    | _ -> (
        match Sys.getenv_opt "REPOMAP_ROOT" with
        | Some dir when String.trim dir <> "" -> String.trim dir
        | _ -> Sys.getcwd ())
  in
  Option.value (git_root base) ~default:base

let git_files root =
  match
    run_capture
      [|
        "git"; "-C"; root; "ls-files"; "--cached"; "--others";
        "--exclude-standard"; "-z";
      |]
  with
  | None -> None
  | Some text ->
      Some
        (String.split_on_char '\000' text
         |> List.filter (fun path -> path <> "" && supported path))

let walk_files root =
  let skip_dirs =
    [
      ".git"; "node_modules"; "_build"; "target"; "dist"; "build";
      ".next"; "__pycache__"; "vendor"; ".venv"; "venv";
    ]
  in
  let found = ref [] in
  let rec walk rel depth =
    if depth <= 12 && List.length !found <= max_files then begin
      let dir =
        if rel = "" then root else Filename.concat root rel
      in
      let entries =
        try Sys.readdir dir |> Array.to_list with Sys_error _ -> []
      in
      List.iter
        (fun name ->
          if not (starts_with "." name) then begin
            let child_rel =
              if rel = "" then name else rel ^ "/" ^ name
            in
            let child = Filename.concat root child_rel in
            match (Unix.lstat child).Unix.st_kind with
            | Unix.S_DIR ->
                if not (List.mem name skip_dirs) then
                  walk child_rel (depth + 1)
            | Unix.S_REG ->
                if supported name then found := child_rel :: !found
            | _ -> ()
            | exception Unix.Unix_error _ -> ()
          end)
        (List.sort String.compare entries)
    end
  in
  walk "" 0;
  List.rev !found

(* ---------- signature extraction ---------- *)

type file_info = {
  path : string;
  defs : (string * string) list; (* name, signature line *)
  refs : (string * int) list; (* identifier, capped count *)
}

let ident = "[A-Za-z_][A-Za-z0-9_']*"

(* (regexp, capture group holding the defined name) *)
let def_patterns =
  List.map
    (fun (pattern, group) -> (Str.regexp pattern, group))
    [
      (* OCaml *)
      ("^let[ \t]+\\(rec[ \t]+\\)?\\(" ^ ident ^ "\\)", 2);
      ("^let[ \t]+module[ \t]+\\([A-Z][A-Za-z0-9_']*\\)", 1);
      ("^module[ \t]+\\(type[ \t]+\\)?\\([A-Z][A-Za-z0-9_']*\\)", 2);
      ("^type[ \t]+\\(nonrec[ \t]+\\)?\\([a-z_][A-Za-z0-9_']*\\)", 2);
      ("^val[ \t]+\\(" ^ ident ^ "\\)", 1);
      ("^class[ \t]+\\(virtual[ \t]+\\)?\\([a-z_][A-Za-z0-9_']*\\)", 2);
      ("^exception[ \t]+\\([A-Z][A-Za-z0-9_']*\\)", 1);
      (* JS/TS *)
      ( "^\\(export[ \t]+\\)?\\(default[ \t]+\\)?\\(async[ \t]+\\)?function\\*?[ \t]+\\("
        ^ ident ^ "\\)",
        4 );
      ( "^\\(export[ \t]+\\)?\\(abstract[ \t]+\\)?class[ \t]+\\("
        ^ ident ^ "\\)",
        3 );
      ("^\\(export[ \t]+\\)?interface[ \t]+\\(" ^ ident ^ "\\)", 2);
      ("^\\(export[ \t]+\\)?enum[ \t]+\\(" ^ ident ^ "\\)", 2);
      ("^\\(export[ \t]+\\)?type[ \t]+\\(" ^ ident ^ "\\)[ \t]*[<=>]", 2);
      ( "^\\(export[ \t]+\\)?\\(const\\|let\\|var\\)[ \t]+\\(" ^ ident
        ^ "\\)[ \t]*[:=][^=]*\\(async[ \t]*\\)?\\((\\|function\\)",
        3 );
      (* Python / Ruby / shell *)
      ("^[ \t]*\\(async[ \t]+\\)?def[ \t]+\\(" ^ ident ^ "\\)", 2);
      ("^[ \t]*class[ \t]+\\([A-Z][A-Za-z0-9_]*\\)", 1);
      ("^\\(" ^ ident ^ "\\)[ \t]*()[ \t]*{", 1);
      (* Go *)
      ("^func[ \t]+\\(([^)]*)[ \t]+\\)?\\(" ^ ident ^ "\\)", 2);
      ("^type[ \t]+\\(" ^ ident ^ "\\)[ \t]+", 1);
      (* Rust / Swift / Kotlin / Scala / Haskell-ish *)
      ( "^[ \t]*\\(pub\\(([^)]*)\\)?[ \t]+\\)?\\(async[ \t]+\\)?\\(unsafe[ \t]+\\)?fn[ \t]+\\("
        ^ ident ^ "\\)",
        5 );
      ( "^[ \t]*\\(pub[ \t]+\\)?\\(struct\\|enum\\|trait\\|union\\|type\\)[ \t]+\\("
        ^ ident ^ "\\)",
        3 );
      ("^[ \t]*impl\\(<[^>]*>\\)?[ \t]+\\(" ^ ident ^ "\\)", 2);
      ( "^[ \t]*\\(public\\|private\\|internal\\|open\\|final\\)?[ \t]*\\(func\\|fun\\)[ \t]+\\("
        ^ ident ^ "\\)",
        3 );
      (* C/C++/Java/PHP: type name(args) { or ; at line start,
         name is not a control keyword (filtered below) *)
      ( "^[A-Za-z_][A-Za-z0-9_:<>,*& \t]*[ \t*&]\\(" ^ ident
        ^ "\\)[ \t]*([^;{}]*)[ \t]*\\({\\|;\\)",
        1 );
      ("^[ \t]*function[ \t]+\\(" ^ ident ^ "\\)", 1);
      ("^namespace[ \t]+\\(" ^ ident ^ "\\)", 1);
    ]

let control_keywords =
  [
    "if"; "for"; "while"; "switch"; "return"; "sizeof"; "catch";
    "else"; "do"; "new"; "delete"; "throw"; "case"; "match";
    "with"; "when"; "assert"; "print"; "printf"; "echo";
  ]

let clean_signature line =
  let text = String.trim line in
  let cut =
    let rec find i =
      if i >= String.length text then String.length text
      else if text.[i] = '{' && i > 0 then i
      else find (i + 1)
    in
    find 0
  in
  let text = String.trim (String.sub text 0 cut) in
  let text =
    if ends_with ";" text || ends_with "=" text then
      String.trim (String.sub text 0 (String.length text - 1))
    else text
  in
  if String.length text > 110 then String.sub text 0 107 ^ "…"
  else text

(* Which def_patterns indexes apply per extension: applying
   every language's patterns to every file invents definitions
   (OCaml [let] lines inside a Python string literal ranked a
   generated test file first on the ococ repo itself). *)
let pattern_indexes_for name =
  let has exts = List.exists (fun ext -> ends_with ext name) exts in
  if has [ ".ml"; ".mli" ] then [ 0; 1; 2; 3; 4; 5; 6 ]
  else if has [ ".ts"; ".tsx"; ".js"; ".jsx"; ".mjs"; ".cjs" ]
  then [ 7; 8; 9; 10; 11; 12 ]
  else if has [ ".py"; ".rb" ] then [ 13; 14 ]
  else if has [ ".sh"; ".bash"; ".zsh" ] then [ 15 ]
  else if has [ ".go" ] then [ 16; 17 ]
  else if has [ ".rs" ] then [ 18; 19; 20 ]
  else if has [ ".swift"; ".kt"; ".kts"; ".scala" ] then [ 21; 14; 8 ]
  else if has [ ".hs"; ".lua"; ".php" ] then [ 23; 13; 14 ]
  else [ 22; 24 ]
(* C/C++/Java and anything else: call-shaped definition +
   namespace *)

let extract_defs ~path content =
  let name = lower (Filename.basename path) in
  let patterns =
    List.filteri
      (fun index _ -> List.mem index (pattern_indexes_for name))
      def_patterns
  in
  (* methods are indented in these languages; elsewhere an
     indented [let]/[function] is a local, not a definition
     worth ranking (OCaml especially) *)
  let allow_indented =
    List.exists (fun ext -> ends_with ext name)
      [ ".py"; ".rb"; ".rs"; ".swift"; ".kt"; ".kts"; ".scala";
        ".java"; ".php"; ".hs"; ".lua" ]
  in
  let seen = Hashtbl.create 64 in
  let defs = ref [] in
  List.iter
    (fun line ->
      let trimmed = String.trim line in
      let indented =
        String.length line > 0 && (line.[0] = ' ' || line.[0] = '\t')
      in
      if
        trimmed <> "" && (allow_indented || not indented)
        && not (starts_with "//" trimmed)
        && not (starts_with "#" trimmed)
        && not (starts_with "*" trimmed)
        && not (starts_with "(*" trimmed)
        && List.length !defs < 200
      then
        List.iter
          (fun (regexp, group) ->
            if Str.string_match regexp trimmed 0 then
              match
                try Some (Str.matched_group group trimmed)
                with Not_found | Invalid_argument _ -> None
              with
              | Some name
                when String.length name >= 2
                     && not (List.mem name control_keywords)
                     && not (Hashtbl.mem seen name) ->
                  Hashtbl.add seen name ();
                  defs := (name, clean_signature line) :: !defs
              | _ -> ())
          patterns)
    (String.split_on_char '\n' content);
  List.rev !defs

let stop_idents =
  [
    "the"; "and"; "for"; "with"; "this"; "that"; "from"; "return";
    "function"; "const"; "let"; "var"; "type"; "module"; "open";
    "import"; "export"; "class"; "struct"; "enum"; "impl"; "pub";
    "fn"; "def"; "func"; "void"; "int"; "string"; "bool"; "true";
    "false"; "null"; "none"; "some"; "self"; "super"; "new";
    "public"; "private"; "static"; "final"; "async"; "await";
    "match"; "when"; "then"; "else"; "begin"; "end"; "value";
    "name"; "data"; "list"; "array"; "result"; "option"; "error";
    "input"; "output"; "count"; "index"; "length"; "size";
  ]

let is_ident_start c =
  (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c = '_'

let is_ident_char c =
  is_ident_start c || (c >= '0' && c <= '9') || c = '\''

let stop_ident_set =
  let table = Hashtbl.create 128 in
  List.iter (fun name -> Hashtbl.replace table name ()) stop_idents;
  table

let extract_refs content =
  let counts = Hashtbl.create 256 in
  let n = String.length content in
  let i = ref 0 in
  while !i < n do
    if is_ident_start content.[!i] then begin
      let start = !i in
      while !i < n && is_ident_char content.[!i] do
        incr i
      done;
      let name = String.sub content start (!i - start) in
      if
        String.length name >= 3 && String.length name <= 64
        && not (Hashtbl.mem stop_ident_set (lower name))
      then begin
        let count =
          Option.value (Hashtbl.find_opt counts name) ~default:0
        in
        if count < 20 then Hashtbl.replace counts name (count + 1)
      end
    end
    else incr i
  done;
  Hashtbl.fold (fun name count acc -> (name, count) :: acc) counts []
  |> List.sort (fun (_, a) (_, b) -> compare b a)
  |> List.filteri (fun index _ -> index < 250)

let parse_file root path =
  match
    read_file_capped (Filename.concat root path) max_file_bytes
  with
  | None -> { path; defs = []; refs = [] }
  | Some content ->
      {
        path;
        defs = extract_defs ~path content;
        refs = extract_refs content;
      }

(* ---------- cache ---------- *)

let cache_dir () =
  Filename.concat (config_dir ()) "repomap-cache"

let cache_path root =
  Filename.concat (cache_dir ())
    (Digest.to_hex (Digest.string root) ^ ".json")

type cache_entry = {
  mtime : float;
  size : int;
  info : file_info;
}

let pairs_json pairs =
  Json.Array
    (List.map
       (fun (name, value) ->
         Json.Array [ Json.String name; Json.String value ])
       pairs)

let refs_json refs =
  Json.Array
    (List.map
       (fun (name, count) ->
         Json.Array
           [ Json.String name; Json.Number (string_of_int count) ])
       refs)

let load_cache root =
  let table = Hashtbl.create 1024 in
  (match read_file_capped (cache_path root) (64 * 1024 * 1024) with
   | Some text -> (
       match Json.parse text with
       | Ok json when get_string "root" json = Some root -> (
           match get "files" json with
           | Some (Json.Array items) ->
               List.iter
                 (fun item ->
                   match
                     ( get_string "path" item,
                       get "mtime" item,
                       get_int "size" item )
                   with
                   | Some path, Some mtime_json, Some size -> (
                       match Json.as_float mtime_json with
                       | Some mtime ->
                           let defs =
                             match get "defs" item with
                             | Some (Json.Array rows) ->
                                 List.filter_map
                                   (function
                                     | Json.Array
                                         [ Json.String n; Json.String s ]
                                       ->
                                         Some (n, s)
                                     | _ -> None)
                                   rows
                             | _ -> []
                           in
                           let refs =
                             match get "refs" item with
                             | Some (Json.Array rows) ->
                                 List.filter_map
                                   (function
                                     | Json.Array
                                         [ Json.String n; count ] -> (
                                         match Json.as_int count with
                                         | Some c -> Some (n, c)
                                         | None -> None)
                                     | _ -> None)
                                   rows
                             | _ -> []
                           in
                           Hashtbl.replace table path
                             {
                               mtime;
                               size;
                               info = { path; defs; refs };
                             }
                       | None -> ())
                   | _ -> ())
                 items
           | _ -> ())
       | _ -> ())
   | None -> ());
  table

let save_cache root entries =
  let json =
    Json.Object
      [
        ("root", Json.String root);
        ( "files",
          Json.Array
            (List.map
               (fun (entry : cache_entry) ->
                 Json.Object
                   [
                     ("path", Json.String entry.info.path);
                     ( "mtime",
                       Json.Number
                         (Printf.sprintf "%.3f" entry.mtime) );
                     ( "size",
                       Json.Number (string_of_int entry.size) );
                     ("defs", pairs_json entry.info.defs);
                     ("refs", refs_json entry.info.refs);
                   ])
               entries) );
      ]
  in
  ignore (write_file_atomic (cache_path root) (Json.to_string json))

let invalidate_cache root =
  try
    Sys.remove (cache_path root);
    true
  with Sys_error _ -> false

(* ---------- build + PageRank ---------- *)

type ranked = { info : file_info; score : float }

type build_result = {
  root : string;
  ranked : ranked list;
  total_files : int;
  truncated_files : int;
  parsed : int;
  cached : int;
  elapsed_ms : int;
  from_git : bool;
}

let build ?root (opts : options) =
  let started = Unix.gettimeofday () in
  let root = resolve_root ?root () in
  if opts.invalidate then ignore (invalidate_cache root);
  let from_git, all_files =
    match git_files root with
    | Some files -> (true, files)
    | None -> (false, walk_files root)
  in
  let total_files = List.length all_files in
  let files, truncated_files =
    if total_files > max_files then
      ( List.filteri (fun index _ -> index < max_files) all_files,
        total_files - max_files )
    else (all_files, 0)
  in
  let cache = load_cache root in
  let parsed = ref 0 and cached = ref 0 in
  let entries =
    List.filter_map
      (fun path ->
        let full = Filename.concat root path in
        match Unix.stat full with
        | stat when stat.Unix.st_kind = Unix.S_REG ->
            let entry =
              match Hashtbl.find_opt cache path with
              | Some entry
                when entry.size = stat.Unix.st_size
                     && abs_float (entry.mtime -. stat.Unix.st_mtime)
                        < 0.001 ->
                  incr cached;
                  entry
              | _ ->
                  incr parsed;
                  {
                    mtime = stat.Unix.st_mtime;
                    size = stat.Unix.st_size;
                    info = parse_file root path;
                  }
            in
            Some entry
        | _ -> None
        | exception Unix.Unix_error _ -> None)
      files
  in
  (* Prune references to symbols nobody defines before the
     graph (and before caching): most identifiers in a file
     are locals/keywords of other languages, and keeping them
     made a warm build on this repo take ~13s. Cached entries
     from older runs get pruned in memory the same way. *)
  let defined = Hashtbl.create 8192 in
  List.iter
    (fun (entry : cache_entry) ->
      List.iter
        (fun (name, _) -> Hashtbl.replace defined name ())
        entry.info.defs)
    entries;
  let entries =
    List.map
      (fun (entry : cache_entry) ->
        {
          entry with
          info =
            {
              entry.info with
              refs =
                List.filter
                  (fun (name, _) -> Hashtbl.mem defined name)
                  entry.info.refs;
            };
        })
      entries
  in
  if !parsed > 0 then save_cache root entries;
  let infos = List.map (fun (entry : cache_entry) -> entry.info) entries in
  let n = List.length infos in
  let index_of = Hashtbl.create (max 16 (n * 2)) in
  List.iteri (fun i info -> Hashtbl.replace index_of info.path i) infos;
  (* symbol -> defining file indexes; ident -> mentioning files *)
  let definers = Hashtbl.create 4096 in
  let mention_df = Hashtbl.create 4096 in
  List.iteri
    (fun i info ->
      List.iter
        (fun (name, _) ->
          let prev =
            Option.value (Hashtbl.find_opt definers name) ~default:[]
          in
          if not (List.mem i prev) then
            Hashtbl.replace definers name (i :: prev))
        info.defs;
      List.iter
        (fun (name, _) ->
          let prev =
            Option.value (Hashtbl.find_opt mention_df name) ~default:0
          in
          Hashtbl.replace mention_df name (prev + 1))
        info.refs)
    infos;
  let idf name =
    let df =
      float_of_int
        (Option.value (Hashtbl.find_opt mention_df name) ~default:0)
    in
    log ((float_of_int n +. 1.0) /. (df +. 1.0)) +. 0.1
  in
  (* out-edges per file: (target, weight), normalized later *)
  let out_edges = Array.make n [] in
  List.iteri
    (fun i info ->
      let weights = Hashtbl.create 64 in
      List.iter
        (fun (name, count) ->
          match Hashtbl.find_opt definers name with
          | None -> ()
          | Some targets when List.length targets > 20 ->
              (* defined everywhere = no structural signal *)
              ()
          | Some targets ->
              (* a symbol defined in many files is weak evidence
                 for each of them *)
              let share =
                float_of_int count *. idf name
                /. float_of_int (List.length targets)
              in
              List.iter
                (fun target ->
                  if target <> i then begin
                    let prev =
                      Option.value
                        (Hashtbl.find_opt weights target)
                        ~default:0.0
                    in
                    Hashtbl.replace weights target (prev +. share)
                  end)
                targets)
        info.refs;
      out_edges.(i) <-
        Hashtbl.fold (fun target w acc -> (target, w) :: acc) weights [])
    infos;
  (* personalization: focus paths / focus symbols boost *)
  let teleport = Array.make n 1.0 in
  List.iteri
    (fun i info ->
      if
        List.exists
          (fun focus -> starts_with focus info.path)
          opts.focus
      then teleport.(i) <- teleport.(i) *. 8.0;
      if
        List.exists
          (fun (name, _) -> List.mem name opts.focus_symbols)
          info.defs
      then teleport.(i) <- teleport.(i) *. 8.0)
    infos;
  let teleport_sum =
    Array.fold_left ( +. ) 0.0 teleport
  in
  let teleport =
    Array.map (fun w -> w /. max teleport_sum 1.0) teleport
  in
  let damping = 0.85 in
  let rank = Array.make n (1.0 /. float_of_int (max n 1)) in
  let converged = ref false in
  let round = ref 0 in
  while (not !converged) && !round < 40 do
    incr round;
    let next =
      Array.map (fun w -> (1.0 -. damping) *. w) teleport
    in
    let dangling = ref 0.0 in
    Array.iteri
      (fun i edges ->
        let total =
          List.fold_left (fun acc (_, w) -> acc +. w) 0.0 edges
        in
        if total <= 0.0 then dangling := !dangling +. rank.(i)
        else
          List.iter
            (fun (target, w) ->
              next.(target) <-
                next.(target)
                +. (damping *. rank.(i) *. w /. total))
            edges)
      out_edges;
    Array.iteri
      (fun i w ->
        next.(i) <- next.(i) +. (damping *. !dangling *. w))
      teleport;
    let delta = ref 0.0 in
    Array.iteri
      (fun i value ->
        delta := max !delta (abs_float (value -. rank.(i))))
      next;
    Array.blit next 0 rank 0 n;
    if !delta < 1e-7 then converged := true
  done;
  (* vendored/test code is context, not the map's subject:
     scale the final score down (teleport alone cannot, the
     incoming edges dominate); an explicit focus on the path
     or one of its symbols exempts it *)
  let path_weight info =
    let focused =
      List.exists (fun focus -> starts_with focus info.path) opts.focus
      || List.exists
           (fun (name, _) -> List.mem name opts.focus_symbols)
           info.defs
    in
    if focused then 1.0
    else
      let segments = String.split_on_char '/' info.path in
      if
        List.exists
          (fun seg ->
            List.mem seg
              [ "vendor"; "third_party"; "third-party";
                "node_modules" ])
          segments
      then 0.02
      else if
        List.exists
          (fun seg ->
            List.mem seg [ "test"; "tests"; "__tests__"; "spec" ])
          segments
      then 0.25
      else 1.0
  in
  let ranked =
    List.mapi
      (fun i info ->
        { info; score = rank.(i) *. path_weight info })
      infos
    |> List.sort (fun a b -> compare b.score a.score)
  in
  {
    root;
    ranked;
    total_files;
    truncated_files;
    parsed = !parsed;
    cached = !cached;
    elapsed_ms =
      int_of_float ((Unix.gettimeofday () -. started) *. 1000.0);
    from_git;
  }

(* ---------- rendering ---------- *)

let estimate_tokens text = (String.length text + 3) / 4

let render result ~tokens =
  let budget_chars = tokens * 4 in
  let buf = Buffer.create 4096 in
  Buffer.add_string buf
    (Printf.sprintf
       "# Repo map (signatures only, PageRank-ranked)\n\
        root: %s\nfiles: %d ranked%s\n\n"
       result.root (List.length result.ranked)
       (if result.truncated_files > 0 then
          Printf.sprintf " (%d more over the %d-file cap, not ranked)"
            result.truncated_files max_files
        else ""));
  let shown = ref 0 in
  let rec go = function
    | [] -> ()
    | entry :: rest ->
        if entry.info.defs <> [] then begin
          let block = Buffer.create 256 in
          Buffer.add_string block entry.info.path;
          Buffer.add_char block '\n';
          List.iter
            (fun (_, signature) ->
              Buffer.add_string block "  ";
              Buffer.add_string block signature;
              Buffer.add_char block '\n')
            entry.info.defs;
          let block = Buffer.contents block in
          if Buffer.length buf + String.length block <= budget_chars
          then begin
            Buffer.add_string buf block;
            incr shown;
            go rest
          end
          else if !shown = 0 then begin
            (* always show at least the top file, cut to budget *)
            let room = max 0 (budget_chars - Buffer.length buf) in
            Buffer.add_string buf
              (String.sub block 0 (min room (String.length block)));
            incr shown
          end
        end
        else go rest
  in
  go result.ranked;
  let with_defs =
    List.length
      (List.filter (fun entry -> entry.info.defs <> []) result.ranked)
  in
  if !shown < with_defs then
    Buffer.add_string buf
      (Printf.sprintf
         "\n… %d more files with signatures omitted (token budget \
          %d; raise --tokens or use --focus)\n"
         (with_defs - !shown) tokens);
  Buffer.contents buf

let stats_lines result =
  [
    Printf.sprintf "root: %s (%s)" result.root
      (if result.from_git then "git ls-files" else "directory walk");
    Printf.sprintf "files: %d ranked, %d total%s"
      (List.length result.ranked) result.total_files
      (if result.truncated_files > 0 then
         Printf.sprintf ", %d over cap" result.truncated_files
       else "");
    Printf.sprintf "parsed: %d, cache hits: %d" result.parsed
      result.cached;
    Printf.sprintf "build: %d ms" result.elapsed_ms;
    "cache: " ^ cache_path result.root;
    Printf.sprintf "config: %s (enabled=%b, tokens=%d)"
      (config_path ()) (load_config_cached ()).enabled
      (load_config_cached ()).tokens;
  ]

let export_map result ~tokens =
  let path = Filename.concat result.root ".repomap.md" in
  match write_file_atomic path (render result ~tokens) with
  | Ok () -> Ok path
  | Error message -> Error message

let copy_to_clipboard text =
  let tools =
    [
      ("wl-copy", [| "wl-copy" |]);
      ("xclip", [| "xclip"; "-selection"; "clipboard" |]);
      ("xsel", [| "xsel"; "--clipboard"; "--input" |]);
      ("pbcopy", [| "pbcopy" |]);
      ("clip.exe", [| "clip.exe" |]);
    ]
  in
  let on_path name =
    let path = Option.value (Sys.getenv_opt "PATH") ~default:"" in
    List.exists
      (fun dir ->
        dir <> ""
        && Sys.file_exists (Filename.concat dir name))
      (String.split_on_char ':' path)
  in
  match List.find_opt (fun (name, _) -> on_path name) tools with
  | None -> false
  | Some (_, argv) -> (
      try
        let oc = Unix.open_process_args_out argv.(0) argv in
        output_string oc text;
        match Unix.close_process_out oc with
        | Unix.WEXITED 0 -> true
        | _ -> false
      with Unix.Unix_error _ | Sys_error _ -> false)
