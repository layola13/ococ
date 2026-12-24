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

(* Unified host/plugin config resolution (lib/platform.ml
   Paths.config, mirrored by the cxu plugin commons):
   OPENCODE_CONFIG_DIR, then $XDG_CONFIG_HOME/opencode, then
   on Win32 %APPDATA%\opencode (USERPROFILE\AppData\Roaming
   when APPDATA is unset), then $HOME/.config/opencode. *)
let config_dir_of ~os_type env =
  let get name =
    match env name with
    | Some value when value <> "" -> Some value
    | _ -> None
  in
  match get "OPENCODE_CONFIG_DIR" with
  | Some dir -> dir
  | None -> (
      match get "XDG_CONFIG_HOME" with
      | Some dir -> Filename.concat dir "opencode"
      | None ->
          if os_type = "Win32" then
            match get "APPDATA" with
            | Some dir -> Filename.concat dir "opencode"
            | None -> (
                match get "USERPROFILE" with
                | Some home ->
                    Filename.concat
                      (Filename.concat
                         (Filename.concat home "AppData")
                         "Roaming")
                      "opencode"
                | None -> (
                    match get "HOME" with
                    | Some home ->
                        Filename.concat
                          (Filename.concat home ".config")
                          "opencode"
                    | None -> ".config/opencode"))
          else
            match get "HOME" with
            | Some home ->
                Filename.concat
                  (Filename.concat home ".config") "opencode"
            | None -> ".config/opencode")

let config_dir () = config_dir_of ~os_type:Sys.os_type Sys.getenv_opt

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

(* The first existing store wins outright: a present but
   invalid cxu-lang.json (or an unsupported locale in it)
   falls back to English, exactly like the cxu-lang plugin,
   instead of silently reading a stale locale.json behind
   it. Only a missing store falls through to the next. *)
let stored_locale () =
  let rec go = function
    | [] -> None
    | path :: rest ->
        if not (Sys.file_exists path) then go rest
        else
          try
            match Json.parse (read_file path) with
            | Ok json -> (
                match Json.find "locale" json with
                | Some (Json.String raw) -> normalize raw
                | _ -> None)
            | Error _ -> None
          with _ -> None
  in
  go (store_paths ())

(* OPENCODE_LOCALE pins the locale for this process: a
   /cxu-lang switch still persists, but the running UI keeps
   the pinned language. Callers that report a switch must
   warn instead of claiming success. *)
let env_locale () =
  match Sys.getenv_opt "OPENCODE_LOCALE" with
  | Some raw when raw <> "" ->
      Some (Option.value (normalize raw) ~default:"en")
  | _ -> None

(* Cached, but hot-reloaded: /cxu-lang is a GLOBAL UI
   language switch (all opencode interfaces, not just cxu),
   so a store write must take effect in the running TUI
   without restart. Stat the stores at most once a second;
   on (mtime, size) change re-read -- mtime alone misses a
   same-tick rewrite whose size differs. Env override stays
   pinned. *)
let current = ref None
let last_check = ref 0.
let last_stamp : (float * int) list ref = ref []

let store_stamp () =
  List.map
    (fun path ->
      try
        let stat = Unix.stat path in
        (stat.Unix.st_mtime, stat.Unix.st_size)
      with _ -> (0., -1))
    (store_paths ())

let fresh_locale () =
  match env_locale () with
  | Some code -> code
  | None -> Option.value (stored_locale ()) ~default:"en"

let locale () =
  let now = Unix.gettimeofday () in
  if now -. !last_check >= 1. then begin
    last_check := now;
    let stamp = store_stamp () in
    if stamp <> !last_stamp then begin
      last_stamp := stamp;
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
  last_stamp := store_stamp ();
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
