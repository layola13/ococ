(* Global UI internationalisation for opencode-fast.

   Locale semantics follow cxu (codex-react-ui freehand,
   apps/web/src/i18n.ts): options en / zh / zh-TW / ja / ko /
   vi / de / fr / es / pt with native labels, storage key
   "codex-ultra.locale", aliases tc/zh-Hant/zh-HK -> zh-TW
   and cn/zh-Hans -> zh, unsupported or unset -> en, and
   per-key fallback pack -> en -> key with {name}
   interpolation. The choice is shared with the cxu-lang
   plugin through ~/.config/opencode/cxu-lang.json (a
   generic locale.json with the same shape is also read).

   [tr] translates an English UI source string through the
   embedded catalog (I18n_catalog); English is the identity,
   so the default UI is byte-identical to the original.
   UI copy only: the system prompt, tool names/descriptions
   and model content are never translated. See
   docs/I18N.md for the plugin standard. *)

let storage_key = "codex-ultra.locale"

let locale_options =
  [
    ("en", "English");
    ("zh", "简体中文");
    ("zh-TW", "繁體中文");
    ("ja", "日本語");
    ("ko", "한국어");
    ("vi", "Tiếng Việt");
    ("de", "Deutsch");
    ("fr", "Français");
    ("es", "Español");
    ("pt", "Português");
  ]

let html_lang = function "zh" -> "zh-CN" | code -> code

let label_of code =
  Option.value (List.assoc_opt code locale_options) ~default:code

let supported code = List.mem_assoc code locale_options

let normalize raw =
  let text = String.trim raw in
  let lower = String.lowercase_ascii text in
  match lower with
  | "tc" | "zh-hant" | "zh-hk" | "zh-tw" -> Some "zh-TW"
  | "cn" | "zh-hans" | "zh-cn" | "zh" -> Some "zh"
  | _ ->
      if supported text then Some text
      else
        match
          List.find_opt
            (fun (code, label) ->
              String.lowercase_ascii code = lower || label = text)
            locale_options
        with
        | Some (code, _) -> Some code
        | None -> (
            match String.index_opt lower '-' with
            | Some i ->
                let base = String.sub lower 0 i in
                if supported base then Some base else None
            | None -> None)

let config_dir () =
  match Sys.getenv_opt "XDG_CONFIG_HOME" with
  | Some dir when dir <> "" -> Filename.concat dir "opencode"
  | _ -> (
      match Sys.getenv_opt "HOME" with
      | Some home when home <> "" ->
          Filename.concat
            (Filename.concat home ".config")
            "opencode"
      | _ -> ".config/opencode")

let store_paths () =
  (match Sys.getenv_opt "CXU_LANG_STORE" with
   | Some path when path <> "" -> [ path ]
   | _ -> [])
  @ [
      Filename.concat (config_dir ()) "cxu-lang.json";
      Filename.concat (config_dir ()) "locale.json";
    ]

let read_file path =
  let ic = open_in_bin path in
  let buf = Buffer.create 1024 in
  (try
     while true do
       Buffer.add_channel buf ic 1024
     done
   with End_of_file -> ());
  close_in ic;
  Buffer.contents buf

let stored_locale () =
  let rec go = function
    | [] -> None
    | path :: rest -> (
        try
          match Json.parse (read_file path) with
          | Ok json -> (
              match Json.find "locale" json with
              | Some (Json.String raw) -> normalize raw
              | _ -> go rest)
          | Error _ -> go rest
        with _ -> go rest)
  in
  go (store_paths ())

(* Cached, but hot-reloaded: /cxu-lang is a GLOBAL UI
   language switch (all opencode interfaces, not just cxu),
   so a store write must take effect in the running TUI
   without restart. Stat the store at most once a second;
   on mtime change re-read. Env override stays pinned. *)
let current = ref None
let last_check = ref 0.
let last_mtime = ref 0.

let store_mtime () =
  List.fold_left
    (fun acc path ->
      try max acc (Unix.stat path).Unix.st_mtime with _ -> acc)
    0. (store_paths ())

let fresh_locale () =
  match Sys.getenv_opt "OPENCODE_LOCALE" with
  | Some raw when raw <> "" ->
      Option.value (normalize raw) ~default:"en"
  | _ -> Option.value (stored_locale ()) ~default:"en"

let locale () =
  let now = Unix.gettimeofday () in
  if now -. !last_check >= 1. then begin
    last_check := now;
    let mtime = store_mtime () in
    if mtime <> !last_mtime then begin
      last_mtime := mtime;
      current := None
    end
  end;
  match !current with
  | Some code -> code
  | None ->
      let code = fresh_locale () in
      current := Some code;
      code

let reload () =
  current := None;
  locale ()

let set_locale code =
  match normalize code with
  | None -> false
  | Some code ->
      current := Some code;
      true

(* Lazy, current-locale only: building the all-locale table at
   module init kept every translation resident even for the
   default English UI (identity). Build on first non-en [tr],
   for that locale only; a locale switch rebuilds. *)
let catalog_table : (string * (string, string) Hashtbl.t) option ref =
  ref None

let table_for code =
  match !catalog_table with
  | Some (cached, table) when cached = code -> table
  | _ ->
      let table = Hashtbl.create 512 in
      List.iter
        (fun (source, translations) ->
          match List.assoc_opt code translations with
          | Some text -> Hashtbl.replace table source text
          | None -> ())
        I18n_catalog.entries;
      catalog_table := Some (code, table);
      table

(* Translate an English UI source string. Identity for en
   and for strings with no catalog entry (fallback chain:
   locale -> en source), matching cxu t() fallback. *)
let tr source =
  let code = locale () in
  if code = "en" then source
  else
    Option.value
      (Hashtbl.find_opt (table_for code) source)
      ~default:source

let replace_all text needle replacement =
  let n = String.length needle and len = String.length text in
  if n = 0 then text
  else
    let buf = Buffer.create len in
    let rec go i =
      if i >= len then ()
      else if i + n <= len && String.sub text i n = needle then begin
        Buffer.add_string buf replacement;
        go (i + n)
      end
      else begin
        Buffer.add_char buf text.[i];
        go (i + 1)
      end
    in
    go 0;
    Buffer.contents buf

(* cxu-style keyed lookup with {name} interpolation, for
   plugin/front-end copy that uses keys instead of source
   strings. [packs] maps locale -> (key, text) list. *)
let t_of_packs packs ?(values = []) key =
  let code = locale () in
  let lookup locale =
    match List.assoc_opt locale packs with
    | Some pack -> List.assoc_opt key pack
    | None -> None
  in
  let template =
    match lookup code with
    | Some text -> text
    | None -> (
        match lookup "en" with
        | Some text -> text
        | None -> key)
  in
  List.fold_left
    (fun current (name, value) ->
      replace_all current ("{" ^ name ^ "}") value)
    template values
