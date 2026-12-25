(* Global i18n: cxu locale semantics (options, aliases,
   fallback, interpolation) + host catalog translation.
   See docs/I18N.md. *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("check failed: " ^ name)

let () =
  check "options order"
    (List.map fst I18n.locale_options
    = [ "en"; "zh"; "zh-TW"; "ja"; "ko"; "vi"; "de"; "fr"; "es"; "pt" ]);
  check "labels"
    (I18n.label_of "zh" = "简体中文"
    && I18n.label_of "pt" = "Português");
  check "htmlLang" (I18n.html_lang "zh" = "zh-CN"
                    && I18n.html_lang "ja" = "ja");
  check "alias tc" (I18n.normalize "tc" = Some "zh-TW");
  check "alias zh-Hant" (I18n.normalize "zh-Hant" = Some "zh-TW");
  check "alias cn" (I18n.normalize "cn" = Some "zh");
  check "alias zh-CN" (I18n.normalize "zh-CN" = Some "zh");
  check "region" (I18n.normalize "en-US" = Some "en");
  check "label input" (I18n.normalize "日本語" = Some "ja");
  check "unsupported" (I18n.normalize "xx" = None);
  (* English identity: default UI byte-identical *)
  check "set en" (I18n.set_locale "en");
  check "en identity" (I18n.tr "Settings" = "Settings");
  check "set zh" (I18n.set_locale "zh");
  check "zh settings" (I18n.tr "Settings" = "设置");
  check "zh search" (I18n.tr "Search" = "搜索");
  check "fallback source"
    (I18n.tr "No such UI string" = "No such UI string");
  check "zh switch session" (I18n.tr "Switch session" = "切换会话");
  check "zh reverse views" (I18n.tr "Reverse Views" = "左右视图互换");
  check "zh two columns" (I18n.tr "Two columns" = "两列");
  check "set ja" (I18n.set_locale "ja");
  check "ja settings" (I18n.tr "Settings" = "設定");
  check "set pt" (I18n.set_locale "pt");
  check "pt settings" (I18n.tr "Settings" <> "Settings");
  (* every catalog entry covers all nine locales *)
  List.iter
    (fun (source, translations) ->
      check ("coverage " ^ source)
        (List.length translations = 9))
    I18n_catalog.entries;
  check "catalog size" (List.length I18n_catalog.entries >= 228);
  (* cxu keyed packs: fallback + interpolation *)
  check "set zh again" (I18n.set_locale "zh");
  let packs =
    [
      ("en", [ ("app.currentRelay", "Current relay: {provider}") ]);
      ("zh", [ ("app.language", "语言") ]);
    ]
  in
  check "pack hit" (I18n.t_of_packs packs "app.language" = "语言");
  check "pack en fallback + interp"
    (I18n.t_of_packs packs
       ~values:[ ("provider", "foo") ]
       "app.currentRelay"
    = "Current relay: foo");
  check "pack key fallback"
    (I18n.t_of_packs packs "missing.key" = "missing.key");
  (* config dir resolution is one shared rule (host and
     cxu plugin): OPENCODE_CONFIG_DIR -> XDG -> APPDATA
     (Win32 only) -> HOME *)
  let env_of pairs name = List.assoc_opt name pairs in
  check "config dir explicit"
    (I18n.config_dir_of ~os_type:"Unix"
       (env_of
          [
            ("OPENCODE_CONFIG_DIR", "/cfg");
            ("XDG_CONFIG_HOME", "/xdg");
            ("HOME", "/home/u");
          ])
    = "/cfg");
  check "config dir xdg"
    (I18n.config_dir_of ~os_type:"Unix"
       (env_of [ ("XDG_CONFIG_HOME", "/xdg"); ("HOME", "/home/u") ])
    = "/xdg/opencode");
  check "config dir appdata win32"
    (I18n.config_dir_of ~os_type:"Win32"
       (env_of [ ("APPDATA", "/appdata"); ("HOME", "/home/u") ])
    = "/appdata/opencode");
  check "config dir appdata ignored unix"
    (I18n.config_dir_of ~os_type:"Unix"
       (env_of [ ("APPDATA", "/appdata"); ("HOME", "/home/u") ])
    = "/home/u/.config/opencode");
  check "config dir xdg beats appdata win32"
    (I18n.config_dir_of ~os_type:"Win32"
       (env_of
          [ ("XDG_CONFIG_HOME", "/xdg"); ("APPDATA", "/appdata") ])
    = "/xdg/opencode");
  check "config dir no home"
    (I18n.config_dir_of ~os_type:"Unix" (env_of [])
    = ".config/opencode");
  (* slash registry translates at render time: switching
     locale re-renders descriptions, switching back restores *)
  let sessions_description () =
    Tui_slash.completion_options ()
    |> List.find_opt (fun o ->
           o.Tui_input.value = "sessions")
    |> Option.map (fun o -> o.Tui_input.description)
  in
  ignore (I18n.set_locale "en");
  check "registry en" (sessions_description () = Some (Some "Switch session"));
  ignore (I18n.set_locale "zh");
  check "registry zh follows locale"
    (sessions_description () = Some (Some "切换会话"));
  ignore (I18n.set_locale "en");
  check "registry back to en"
    (sessions_description () = Some (Some "Switch session"));
  (* composer placeholder examples re-translate on a live
     switch: a module-level list froze the startup locale,
     so zh -> en kept the Chinese example until restart *)
  let placeholder_state =
    Tui.create ~agent:"build" ~model:"gpt-5" ~provider:"OpenAI"
      ~directory:"~/project" (Session.create "ses_i18n")
  in
  let contains haystack needle =
    let h = String.length haystack and n = String.length needle in
    let rec go i =
      i + n <= h && (String.sub haystack i n = needle || go (i + 1))
    in
    go 0
  in
  ignore (I18n.set_locale "zh");
  check "placeholder zh"
    (contains (Tui.placeholder_text placeholder_state) "随便问");
  ignore (I18n.set_locale "en");
  check "placeholder back to en without restart"
    (contains (Tui.placeholder_text placeholder_state) "Ask anything"
    && not
         (contains (Tui.placeholder_text placeholder_state) "随便问")
    && not
         (contains (Tui.placeholder_text placeholder_state) "修复")
    && not
         (contains (Tui.placeholder_text placeholder_state) "技术栈"));
  (* mini builtin descriptions follow locale too *)
  ignore (I18n.set_locale "zh");
  check "mini zh"
    (Tui_slash.mini_options ()
     |> List.exists (fun o ->
            o.Tui_slash.mini_name = "exit"
            && o.Tui_slash.mini_description = "关闭 OpenCode"));
  ignore (I18n.set_locale "en");
  (* every tr/trv key used by the cxu panels exists in the
     en pack (a missing key silently falls back to the
     English literal, hiding untranslated UI) *)
  let find_repo_root () =
    let rec up dir depth =
      if depth > 8 then None
      else if
        Sys.file_exists
          (Filename.concat dir "plugins/cxu/locales/en.json")
      then Some dir
      else up (Filename.dirname dir) (depth + 1)
    in
    up (Sys.getcwd ()) 0
  in
  (match find_repo_root () with
   | None -> ()
   | Some root ->
       let read path =
         let ic = open_in_bin path in
         let text =
           really_input_string ic (in_channel_length ic)
         in
         close_in ic;
         text
       in
       let en_keys =
         match
           Json.parse
             (read
                (Filename.concat root
                   "plugins/cxu/locales/en.json"))
         with
         | Ok (Json.Object fields) -> List.map fst fields
         | _ -> []
       in
       check "en pack readable" (List.length en_keys > 2000);
       (* zh / zh-TW packs cover every en key (the other
          packs match the reference's own gaps and fall
          back per key; these two are complete) *)
       List.iter
         (fun code ->
           let keys =
             match
               Json.parse
                 (read
                    (Filename.concat root
                       ("plugins/cxu/locales/" ^ code ^ ".json")))
             with
             | Ok (Json.Object fields) -> List.map fst fields
             | _ -> []
           in
           List.iter
             (fun key ->
               check (code ^ " pack covers en key: " ^ key)
                 (List.mem key keys))
             en_keys)
         [ "zh"; "zh-TW" ];
       let keys_of_source text =
         let keys = ref [] in
         let len = String.length text in
         let i = ref 0 in
         while !i < len do
           let at prefix =
             let plen = String.length prefix in
             !i + plen <= len
             && String.sub text !i plen = prefix
           in
           if at "tr \"" || at "trv \"" then begin
             let start =
               !i + if at "trv \"" then 5 else 4
             in
             let rec close j =
               if j >= len || text.[j] = '"' then j
               else close (j + 1)
             in
             let stop = close start in
             keys :=
               String.sub text start (stop - start) :: !keys;
             i := stop
           end
           else incr i
         done;
         !keys
       in
       List.iter
         (fun rel ->
           let keys =
             keys_of_source (read (Filename.concat root rel))
           in
           List.iter
             (fun key ->
               check ("panel key in en pack: " ^ key)
                 (List.mem key en_keys))
             keys)
         [ "plugins/cxu/cxu_panels.ml"; "plugins/cxu/tui.ml" ]);
  ignore (I18n.set_locale "en");
  print_endline "test_i18n ok"
