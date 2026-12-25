(* cxu-lang plugin core: UI language switching for
   opencode-fast, as an independent plugin.

   Semantics copied from codex-react-ui (freehand branch),
   apps/web/src/i18n.ts + apps/web/src/locales/*.json:

   - locale options, in cxu order: en English, zh 简体中文,
     zh-TW 繁體中文, ja 日本語, ko 한국어, vi Tiếng Việt,
     de Deutsch, fr Français, es Español, pt Português
   - storage key "codex-ultra.locale"; stored aliases
     tc / zh-Hant / zh-HK -> zh-TW, cn / zh-Hans -> zh;
     anything unsupported (or nothing stored) -> en
   - html lang map: zh -> zh-CN, the rest identity
   - t(key, values): pack[locale] ?? pack[en] ?? key, then
     replaceAll "{name}" interpolation; incomplete packs
     never crash, they fall back to English per key
   - the locale packs shipped in locales/ are cxu's own
     translation tables (cn.json renamed zh.json, tc.json
     renamed zh-TW.json), loaded lazily: only the chosen
     pack plus en are read.

   The choice persists in cxu-lang.json under the config
   dir (OPENCODE_CONFIG_DIR, else $XDG_CONFIG_HOME/opencode,
   else $HOME/.config/opencode, else ./.config/opencode);
   OPENCODE_LOCALE overrides it for one process. The store
   and the locale packs are re-read when their mtime+size
   stamp changes, so a switch (or a pack edit) takes
   effect without restarting the plugin process.
   No hooks: the system prompt and tool surface are never
   touched; this only switches UI copy. Everything this
   plugin renders (picker, toasts, sidebar slot text, CLI)
   follows the locale, and other plugins/frontends can
   read the same store and packs. *)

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

(* cxu readStoredLocale, plus label/region spellings a user
   may type at /cxu-lang (zh-CN, en-US, 简体中文, ...). *)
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
            (* region suffix: en-US -> en, ja-JP -> ja *)
            match String.index_opt lower '-' with
            | Some i ->
                let base = String.sub lower 0 i in
                if supported base then Some base else None
            | None -> None)

(* ---- paths ---- *)

(* Same resolution as the host (lib/platform.ml
   Paths.config + lib/i18n.ml) and cxu-theme. *)
let config_dir () =
  (* Unified host/plugin resolution (lib/platform.ml
     Paths.config): OPENCODE_CONFIG_DIR, then
     $XDG_CONFIG_HOME/opencode, then on Win32
     %APPDATA%\opencode (roaming; USERPROFILE\AppData\Roaming
     when APPDATA is unset), then $HOME/.config/opencode,
     and with no home at all a cwd-relative
     .config/opencode instead of crashing. *)
  let env name =
    match Sys.getenv_opt name with
    | Some value when value <> "" -> Some value
    | _ -> None
  in
  match env "OPENCODE_CONFIG_DIR" with
  | Some dir -> dir
  | None -> (
      match env "XDG_CONFIG_HOME" with
      | Some dir -> Filename.concat dir "opencode"
      | None ->
          if Sys.os_type = "Win32" then
            match env "APPDATA" with
            | Some dir -> Filename.concat dir "opencode"
            | None -> (
                match env "USERPROFILE" with
                | Some home ->
                    Filename.concat
                      (Filename.concat
                         (Filename.concat home "AppData")
                         "Roaming")
                      "opencode"
                | None -> (
                    match env "HOME" with
                    | Some home ->
                        Filename.concat
                          (Filename.concat home ".config")
                          "opencode"
                    | None -> ".config/opencode"))
          else
            match env "HOME" with
            | Some home ->
                Filename.concat
                  (Filename.concat home ".config") "opencode"
            | None -> ".config/opencode")

let store_path () =
  match Sys.getenv_opt "CXU_LANG_STORE" with
  | Some path when path <> "" -> path
  | _ -> Filename.concat (config_dir ()) "cxu-lang.json"

(* Locale packs ship beside the plugin executable and in
   the installed plugin dir. The package is "cxu" now; the
   old "cxu-lang" install dir is still probed so an older
   install keeps working. Resolution is cached (t() must
   not stat a candidate list per call) and re-probed only
   when the cached dir loses its en.json. *)
let locales_dir_cache : string option option ref = ref None

let locales_dir () =
  match !locales_dir_cache with
  | Some (Some dir)
    when Sys.file_exists (Filename.concat dir "en.json") ->
      Some dir
  | _ ->
      let plugin_locales base name =
        Filename.concat
          (Filename.concat (Filename.concat base "plugin") name)
          "locales"
      in
      let candidates =
        (match Sys.getenv_opt "CXU_LANG_LOCALES" with
         | Some dir when dir <> "" -> [ dir ]
         | _ -> [])
        @ [
            Filename.concat
              (Filename.dirname Sys.executable_name)
              "locales";
            plugin_locales (config_dir ()) "cxu";
            plugin_locales (config_dir ()) "cxu-lang";
            plugin_locales ".opencode" "cxu";
            plugin_locales ".opencode" "cxu-lang";
            Filename.concat
              (Filename.concat "plugins" "cxu") "locales";
            Filename.concat
              (Filename.concat "plugins" "cxu-lang") "locales";
            "locales";
          ]
      in
      let found =
        List.find_opt
          (fun dir ->
            Sys.file_exists (Filename.concat dir "en.json"))
          candidates
      in
      locales_dir_cache := Some found;
      found

(* ---- small IO / JSON helpers ---- *)

let mkdir_p dir =
  let rec go path =
    if path <> "" && path <> "/" && not (Sys.file_exists path)
    then begin
      go (Filename.dirname path);
      try Unix.mkdir path 0o755 with Unix.Unix_error _ -> ()
    end
  in
  go dir

let read_file path =
  let ic = open_in_bin path in
  let buf = Buffer.create 4096 in
  (try
     while true do
       Buffer.add_channel buf ic 4096
     done
   with End_of_file -> ());
  close_in ic;
  Buffer.contents buf

let write_file path text =
  mkdir_p (Filename.dirname path);
  let tmp = path ^ ".tmp" in
  let oc =
    open_out_gen [ Open_wronly; Open_creat; Open_trunc ] 0o644 tmp
  in
  output_string oc text;
  close_out oc;
  Unix.rename tmp path

let fields_of = function Json.Object fields -> fields | _ -> []

let get_string name json =
  match List.assoc_opt name (fields_of json) with
  | Some (Json.String text) -> Some text
  | _ -> None

(* ---- stored locale ---- *)

(* (mtime, size) stamp: a rewrite inside the same mtime
   tick still reloads when the size differs, and a
   same-size rewrite reloads when the mtime moves. *)
type stamp = (float * int) option

let stamp_of path : stamp =
  try
    let stat = Unix.stat path in
    Some (stat.Unix.st_mtime, stat.Unix.st_size)
  with Unix.Unix_error _ -> None

let locale_cache : (string * stamp * string) option ref =
  ref None

let locale_checked_at = ref 0.

let stored_locale () =
  let path = store_path () in
  let now = Unix.gettimeofday () in
  (* t() is called per rendered string; stat the store at
     most 4x/sec, a switch still lands within 250ms *)
  let stamp =
    match !locale_cache with
    | Some (cached_path, cached_stamp, _)
      when cached_path = path && now -. !locale_checked_at < 0.25 ->
        cached_stamp
    | _ ->
        locale_checked_at := now;
        stamp_of path
  in
  match !locale_cache with
  | Some (cached_path, cached_stamp, code)
    when cached_path = path && cached_stamp = stamp ->
      code
  | _ ->
      let code =
        let stored =
          try
            match Json.parse (read_file path) with
            | Ok json -> get_string "locale" json
            | Error _ -> None
          with _ -> None
        in
        match stored with
        | Some raw -> Option.value (normalize raw) ~default:"en"
        | None -> "en"
      in
      locale_cache := Some (path, stamp, code);
      code

(* OPENCODE_LOCALE pins this process: persisting a switch
   does not change the running UI until restart. *)
let env_locale () =
  match Sys.getenv_opt "OPENCODE_LOCALE" with
  | Some raw when raw <> "" ->
      Some (Option.value (normalize raw) ~default:"en")
  | _ -> None

let current_locale () =
  match env_locale () with
  | Some code -> code
  | None -> stored_locale ()

(* Persist the choice (merging into any existing store
   object so unknown fields survive) and refresh the
   cache stamp. False when the code is unsupported or
   the write fails -- never a silent in-memory-only
   switch. *)
let set_locale raw =
  match normalize raw with
  | None -> false
  | Some code -> (
      try
        let existing =
          try
            match Json.parse (read_file (store_path ())) with
            | Ok json -> fields_of json
            | Error _ -> []
          with _ -> []
        in
        let fields =
          ("locale", Json.String code)
          :: ("storageKey", Json.String storage_key)
          :: ("htmlLang", Json.String (html_lang code))
          :: List.filter
               (fun (key, _) ->
                 key <> "locale" && key <> "storageKey"
                 && key <> "htmlLang")
               existing
        in
        write_file (store_path ())
          (Json.to_string (Json.Object fields) ^ "\n");
        locale_cache :=
          Some (store_path (), stamp_of (store_path ()), code);
        true
      with _ -> false)

(* ---- packs + t() ---- *)

let pack_cache :
    ( string,
      string option * stamp * float * (string, string) Hashtbl.t )
    Hashtbl.t =
  Hashtbl.create 4

let load_pack code =
  let path =
    match locales_dir () with
    | Some dir -> Some (Filename.concat dir (code ^ ".json"))
    | None -> None
  in
  let now = Unix.gettimeofday () in
  match Hashtbl.find_opt pack_cache code with
  | Some (cached_path, _, checked_at, pack)
    when cached_path = path && now -. checked_at < 0.25 ->
      pack
  | _ -> (
  let stamp =
    match path with Some path -> stamp_of path | None -> None
  in
  match Hashtbl.find_opt pack_cache code with
  | Some (cached_path, cached_stamp, _, pack)
    when cached_path = path && cached_stamp = stamp ->
      Hashtbl.replace pack_cache code (path, stamp, now, pack);
      pack
  | _ ->
      let pack = Hashtbl.create 1024 in
      (match path with
       | Some path -> (
           try
             match Json.parse (read_file path) with
             | Ok json ->
                 List.iter
                   (fun (key, value) ->
                     match value with
                     | Json.String text ->
                         Hashtbl.replace pack key text
                     | _ -> ())
                   (fields_of json)
             | Error _ -> ()
           with _ -> ())
       | None -> ());
      Hashtbl.replace pack_cache code (path, stamp, now, pack);
      pack)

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

(* cxu t(): pack ?? en ?? key, then {name} interpolation. *)
let t ?(locale = current_locale ()) ?(values = []) key =
  let pack = load_pack locale in
  let template =
    match Hashtbl.find_opt pack key with
    | Some text -> text
    | None -> (
        match Hashtbl.find_opt (load_pack "en") key with
        | Some text -> text
        | None -> key)
  in
  List.fold_left
    (fun current (name, value) ->
      replace_all current ("{" ^ name ^ "}") value)
    template values

(* Honest coverage: a missing pack file is NOT 100% (the
   old stats divided by an empty en pack), and entries
   whose text is byte-identical to English are counted
   separately instead of inflating "translated". *)
type pack_stats = {
  pack_size : int;
  covered : int; (* en keys present in the pack *)
  identical : int; (* of those, text identical to en *)
  total : int; (* en keys *)
  pack_missing : bool; (* no pack file / no locales dir *)
  en_missing : bool;
}

let pack_file code =
  match locales_dir () with
  | Some dir ->
      let path = Filename.concat dir (code ^ ".json") in
      if Sys.file_exists path then Some path else None
  | None -> None

let pack_stats_full code =
  let pack = load_pack code and en = load_pack "en" in
  let total = Hashtbl.length en in
  let covered, identical =
    Hashtbl.fold
      (fun key text (covered, identical) ->
        match Hashtbl.find_opt pack key with
        | Some translated ->
            ( covered + 1,
              if translated = text then identical + 1 else identical )
        | None -> (covered, identical))
      en (0, 0)
  in
  {
    pack_size = Hashtbl.length pack;
    covered;
    identical;
    total;
    pack_missing = pack_file code = None;
    en_missing = pack_file "en" = None;
  }

let pack_stats code =
  let stats = pack_stats_full code in
  (stats.pack_size, stats.covered, stats.total)

(* ---- plugin's own UI copy, per locale ---- *)

let ui locale key =
  let table =
    [
      ( "en",
        [
          ("current", "Current language");
          ("changed", "Language switched to {label} ({code})");
          ("choose", "Choose a language: /cxu-lang <code>");
          ("unknown", "Unknown language: {input}");
          ("coverage", "Translation coverage");
          ("keys", "keys");
          ("missing", "missing keys fall back to English");
          ("pinned", "warning: OPENCODE_LOCALE={pinned} pins this process; the saved choice applies after restart");
          ("packMissing", "locale pack missing; English fallback");
          ("identical", "identical to English");
          ("note", "UI copy only; the system prompt is untouched");
        ] );
      ( "zh",
        [
          ("current", "当前语言");
          ("changed", "语言已切换为 {label} ({code})");
          ("choose", "选择语言：/cxu-lang <代码>");
          ("unknown", "未知语言：{input}");
          ("coverage", "翻译覆盖率");
          ("keys", "条");
          ("missing", "缺失条目自动回退英文");
          ("pinned", "警告：OPENCODE_LOCALE={pinned} 钉死本进程；已保存的选择重启后生效");
          ("packMissing", "语言包缺失；回退英文");
          ("identical", "与英文相同");
          ("note", "只切换界面文案，不改系统提示词");
        ] );
      ( "zh-TW",
        [
          ("current", "目前語言");
          ("changed", "語言已切換為 {label} ({code})");
          ("choose", "選擇語言：/cxu-lang <代碼>");
          ("unknown", "未知語言：{input}");
          ("coverage", "翻譯覆蓋率");
          ("keys", "條");
          ("missing", "缺失條目自動回退英文");
          ("pinned", "警告：OPENCODE_LOCALE={pinned} 釘死本程序；已儲存的選擇重新啟動後生效");
          ("packMissing", "語言包缺失；回退英文");
          ("identical", "與英文相同");
          ("note", "只切換介面文案，不改系統提示詞");
        ] );
      ( "ja",
        [
          ("current", "現在の言語");
          ("changed", "言語を {label} ({code}) に切り替えました");
          ("choose", "言語を選択: /cxu-lang <コード>");
          ("unknown", "不明な言語: {input}");
          ("coverage", "翻訳カバレッジ");
          ("keys", "件");
          ("missing", "不足分は英語にフォールバック");
          ("pinned", "警告: OPENCODE_LOCALE={pinned} がこのプロセスを固定しています。保存した選択は再起動後に有効です");
          ("packMissing", "ロケールパックがありません。英語にフォールバック");
          ("identical", "英語と同一");
          ("note", "UI 文言のみ。システムプロンプトは変更しません");
        ] );
      ( "ko",
        [
          ("current", "현재 언어");
          ("changed", "언어가 {label} ({code})(으)로 전환되었습니다");
          ("choose", "언어 선택: /cxu-lang <코드>");
          ("unknown", "알 수 없는 언어: {input}");
          ("coverage", "번역 커버리지");
          ("keys", "개");
          ("missing", "누락 항목은 영어로 대체");
          ("pinned", "경고: OPENCODE_LOCALE={pinned}가 이 프로세스를 고정합니다. 저장한 선택은 재시작 후 적용됩니다");
          ("packMissing", "로케일 팩 없음; 영어로 대체");
          ("identical", "영어와 동일");
          ("note", "UI 문구만 전환, 시스템 프롬프트는 그대로");
        ] );
      ( "vi",
        [
          ("current", "Ngôn ngữ hiện tại");
          ("changed", "Đã chuyển ngôn ngữ sang {label} ({code})");
          ("choose", "Chọn ngôn ngữ: /cxu-lang <mã>");
          ("unknown", "Ngôn ngữ không rõ: {input}");
          ("coverage", "Độ phủ bản dịch");
          ("keys", "mục");
          ("missing", "mục thiếu sẽ dùng tiếng Anh");
          ("pinned", "cảnh báo: OPENCODE_LOCALE={pinned} ghim tiến trình này; lựa chọn đã lưu áp dụng sau khi khởi động lại");
          ("packMissing", "thiếu gói ngôn ngữ; dùng tiếng Anh");
          ("identical", "giống tiếng Anh");
          ("note", "Chỉ đổi chữ giao diện, không đổi system prompt");
        ] );
      ( "de",
        [
          ("current", "Aktuelle Sprache");
          ("changed", "Sprache gewechselt zu {label} ({code})");
          ("choose", "Sprache wählen: /cxu-lang <Code>");
          ("unknown", "Unbekannte Sprache: {input}");
          ("coverage", "Übersetzungsabdeckung");
          ("keys", "Einträge");
          ("missing", "fehlende Einträge fallen auf Englisch zurück");
          ("pinned", "Warnung: OPENCODE_LOCALE={pinned} fixiert diesen Prozess; die gespeicherte Wahl gilt nach Neustart");
          ("packMissing", "Locale-Paket fehlt; Englisch als Fallback");
          ("identical", "identisch mit Englisch");
          ("note", "Nur UI-Texte; System-Prompt bleibt unverändert");
        ] );
      ( "fr",
        [
          ("current", "Langue actuelle");
          ("changed", "Langue basculée vers {label} ({code})");
          ("choose", "Choisir une langue : /cxu-lang <code>");
          ("unknown", "Langue inconnue : {input}");
          ("coverage", "Couverture de traduction");
          ("keys", "entrées");
          ("missing", "les entrées manquantes retombent en anglais");
          ("pinned", "attention : OPENCODE_LOCALE={pinned} épingle ce processus ; le choix enregistré s’appliquera après redémarrage");
          ("packMissing", "pack de langue manquant ; repli en anglais");
          ("identical", "identique à l’anglais");
          ("note", "Textes UI seulement ; system prompt inchangé");
        ] );
      ( "es",
        [
          ("current", "Idioma actual");
          ("changed", "Idioma cambiado a {label} ({code})");
          ("choose", "Elige un idioma: /cxu-lang <código>");
          ("unknown", "Idioma desconocido: {input}");
          ("coverage", "Cobertura de traducción");
          ("keys", "entradas");
          ("missing", "las entradas faltantes usan inglés");
          ("pinned", "aviso: OPENCODE_LOCALE={pinned} fija este proceso; la elección guardada se aplicará al reiniciar");
          ("packMissing", "falta el paquete de idioma; se usa inglés");
          ("identical", "idéntico al inglés");
          ("note", "Solo textos de UI; system prompt intacto");
        ] );
      ( "pt",
        [
          ("current", "Idioma atual");
          ("changed", "Idioma alterado para {label} ({code})");
          ("choose", "Escolha um idioma: /cxu-lang <código>");
          ("unknown", "Idioma desconhecido: {input}");
          ("coverage", "Cobertura de tradução");
          ("keys", "entradas");
          ("missing", "entradas ausentes usam inglês");
          ("pinned", "aviso: OPENCODE_LOCALE={pinned} fixa este processo; a escolha guardada vale após reiniciar");
          ("packMissing", "pacote de idioma em falta; usa inglês");
          ("identical", "idêntico ao inglês");
          ("note", "Só textos da UI; system prompt intacto");
        ] );
    ]
  in
  let pack =
    Option.value (List.assoc_opt locale table)
      ~default:(List.assoc "en" table)
  in
  Option.value (List.assoc_opt key pack) ~default:key

let ui_t locale key values =
  List.fold_left
    (fun current (name, value) ->
      replace_all current ("{" ^ name ^ "}") value)
    (ui locale key) values

(* ---- commands ---- *)

let command_names =
  [
    ("cxu-lang", "UI language: list or switch (/cxu-lang zh)");
    ("cxu-lang-list", "List UI languages");
    ("cxu-lang-status", "Current UI language and pack coverage");
    ("cxu-lang-t", "Translate a cxu i18n key (/cxu-lang app.language)");
    ("cxu-lang-help", "cxu-lang help");
  ]

let split_words text =
  String.split_on_char ' ' text
  |> List.map String.trim
  |> List.filter (fun word -> word <> "")

let list_lines () =
  let current = current_locale () in
  (t ~locale:current "app.language" ^ " · "
   ^ ui current "choose")
  :: List.map
       (fun (code, label) ->
         Printf.sprintf "%s %s  %s" 
           (if code = current then "●" else "○")
           label code)
       locale_options

let status_lines () =
  let current = current_locale () in
  let stats = pack_stats_full current in
  let coverage =
    if stats.en_missing then
      Printf.sprintf "%s: %s (en pack missing)"
        (ui current "coverage") (ui current "packMissing")
    else if stats.pack_missing then
      Printf.sprintf "%s: 0/%d %s (0%%); %s"
        (ui current "coverage") stats.total (ui current "keys")
        (ui current "packMissing")
    else
      let percent =
        if stats.total = 0 then 0
        else stats.covered * 100 / stats.total
      in
      Printf.sprintf
        "%s: %d/%d %s (%d%%), %d %s, pack %d %s; %s"
        (ui current "coverage") stats.covered stats.total
        (ui current "keys") percent stats.identical
        (ui current "identical") stats.pack_size
        (ui current "keys") (ui current "missing")
  in
  [
    Printf.sprintf "%s: %s (%s, htmlLang %s)"
      (ui current "current") (label_of current) current
      (html_lang current);
    coverage;
    "store: " ^ store_path ();
    "locales: "
    ^ Option.value (locales_dir ()) ~default:"(not found)";
  ]
  @ (match env_locale () with
     | Some pinned ->
         [
           ui_t current "pinned" [ ("pinned", pinned) ];
         ]
     | None -> [])
  @ [ ui current "note" ]

let help_lines () =
  let current = current_locale () in
  [
    "/cxu-lang [code|label]  " ^ ui current "choose";
    "/cxu-lang-list | /cxu-lang-status";
    "/cxu-lang-t <key> [name=value ...]";
    "codes: "
    ^ String.concat " "
        (List.map fst locale_options);
    ui current "note";
  ]

(* name=value pairs for /cxu-lang: a value may contain
   spaces (cxu t() values are arbitrary strings, e.g.
   provider=Deep Key); it runs until the next " name="
   pair or end of input. *)
let parse_values text =
  let len = String.length text in
  let is_name_char c =
    (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
    || (c >= '0' && c <= '9') || c = '_' || c = '-'
  in
  (* index of the next " name=" at or after [from] *)
  let rec next_pair from =
    if from >= len then None
    else if text.[from] = ' ' then
      let rec scan i =
        if i < len && is_name_char text.[i] then scan (i + 1) else i
      in
      let stop = scan (from + 1) in
      if stop > from + 1 && stop < len && text.[stop] = '=' then
        Some from
      else next_pair (from + 1)
    else next_pair (from + 1)
  in
  let rec go start acc =
    if start >= len then List.rev acc
    else
      match String.index_from_opt text start '=' with
      | None -> List.rev acc
      | Some eq ->
          let name = String.trim (String.sub text start (eq - start)) in
          let value_start = eq + 1 in
          let value_end, next =
            match next_pair value_start with
            | Some space -> (space, space + 1)
            | None -> (len, len)
          in
          let value =
            String.trim
              (String.sub text value_start (value_end - value_start))
          in
          if name = "" then go next acc
          else go next ((name, value) :: acc)
  in
  go 0 []

let exec name input =
  let input = String.trim input in
  match name with
  | "cxu-lang-list" -> Ok (list_lines ())
  | "cxu-lang-status" -> Ok (status_lines ())
  | "cxu-lang-help" -> Ok (help_lines ())
  | "cxu-lang-t" -> (
      match split_words input with
      | [] -> Error "usage: /cxu-lang-t <key> [name=value ...]"
      | key :: _ ->
          let rest =
            let start = String.length key in
            if start >= String.length input then ""
            else
              String.trim
                (String.sub input start
                   (String.length input - start))
          in
          Ok [ t ~values:(parse_values rest) key ])
  | "cxu-lang" -> (
      if input = "" || input = "list" then Ok (list_lines ())
      else if input = "status" then Ok (status_lines ())
      else if input = "help" then Ok (help_lines ())
      else
        match normalize input with
        | Some code ->
            if not (set_locale code) then
              Error
                ("failed to persist locale to " ^ store_path ())
            else
              Ok
                ([
                   ui_t code "changed"
                     [ ("label", label_of code); ("code", code) ];
                   t ~locale:code "app.language" ^ ": "
                   ^ label_of code;
                 ]
                @ (match env_locale () with
                   | Some pinned when pinned <> code ->
                       [
                         ui_t code "pinned"
                           [ ("pinned", pinned) ];
                       ]
                   | _ -> [])
                @ [ ui code "note" ])
        | None ->
            Error
              (ui_t (current_locale ()) "unknown"
                 [ ("input", input) ]
              ^ " ("
              ^ String.concat " " (List.map fst locale_options)
              ^ ")"))
  | other -> Error ("Unknown command: " ^ other)

(* Sidebar slot text, computed fresh on every call from
   the stamp-checked store, so it follows a language
   switch as soon as the caller re-renders the slot.
   [slot_texts] is the same value in the plugin SDK's
   (placement, path, text) shape. *)
let slot_text () =
  let current = current_locale () in
  Printf.sprintf "cxu-lang: %s (%s) (/cxu-lang)"
    (label_of current) current

let slot_texts () =
  [ ("append", "sidebar.content", slot_text ()) ]

let exec_args name args = exec name (String.concat " " args)
