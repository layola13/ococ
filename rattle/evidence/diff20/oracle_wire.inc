(* config_wire: scenario fragment, assumes hex/p/po/pj.
   Output lines prefixed wire_, mirroring rattle_wire.inc.
   Real FS fixture /tmp/xhj_rattle20_fix (run script resets):
   proj/.git + proj/sub, plain/, data/tool-output with old/new
   retained files. *)
let wire_run () =
  let cfg ?shell ?snapshots extra : Config.t = { shell; snapshots; extra } in
  let jobj fields = Json.Object fields in
  let jstr s = Json.String s in
  let jnum n = Json.Number (string_of_int n) in
  let show label (t : Config_wire.t) =
    p label
      (Printf.sprintf
         "shell=%s snap_enabled=%b snap_flag=%b limits=%d/%d ws_sel=%s \
          image=%s/%s/%s/%s comp=%s/%s/%s/%s watcher=[%s] worktree=%s \
          entries=%d current=%d loaded=%d subs=%d home=%s dir=%s"
         (Option.value t.shell.Shell_select.shell ~default:"-")
         (Snapshot.enabled t.snapshot) t.snapshot.Snapshot.enabled
         t.tool_output.Tool_output.limits.max_lines
         t.tool_output.Tool_output.limits.max_bytes
         (match Config_observers.websearch_selection t.websearch with
          | None -> "-"
          | Some Disabled -> "disabled"
          | Some Random -> "random"
          | Some (Provider id) -> "provider:" ^ id)
         (match t.image_limits.auto_resize with
          | None -> "-" | Some b -> string_of_bool b)
         (match t.image_limits.max_width with
          | None -> "-" | Some n -> string_of_int n)
         (match t.image_limits.max_height with
          | None -> "-" | Some n -> string_of_int n)
         (match t.image_limits.max_base64_bytes with
          | None -> "-" | Some n -> string_of_int n)
         (match t.compaction.auto with
          | None -> "-" | Some b -> string_of_bool b)
         (match t.compaction.background with
          | None -> "-" | Some b -> string_of_bool b)
         (match t.compaction.buffer with
          | None -> "-" | Some n -> string_of_int n)
         (match t.compaction.keep with
          | None -> "-" | Some n -> string_of_int n)
         (String.concat "," !(t.watcher_ignore))
         (Option.value !(t.worktree_directory) ~default:"-")
         (List.length t.entries) (List.length !(t.current))
         (List.length t.loaded.Config_observers.entries)
         (List.length !(t.subscribers)) t.home t.directory)
  in
  let fix = "/tmp/xhj_rattle20_fix" in
  let paths : Global_paths.t =
    { home = fix ^ "/home"; data = fix ^ "/data"; cache = "";
      config = ""; state = ""; tmp = ""; bin = ""; log = "";
      repos = ""; db = "" }
  in
  let e1 =
    [ Config_load.Document
        { path = Some "a.json";
          info =
            cfg ~shell:"/bin/first" ~snapshots:false
              [ ("tool_output",
                 jobj [ ("max_lines", jnum 11); ("max_bytes", jnum 22) ]);
                ("websearch", jobj [ ("provider", jstr "prov1") ]);
                ("media",
                 jobj
                   [ ("image",
                      jobj
                        [ ("auto_resize", Json.Bool true);
                          ("max_width", jnum 100) ]) ]);
                ("compaction",
                 jobj
                   [ ("auto", Json.Bool true); ("buffer", jnum 5);
                     ("keep", jobj [ ("tokens", jnum 9) ]) ]);
                ("watcher",
                 jobj [ ("ignore", Json.Array [ jstr "a"; jnum 3; jstr "b" ]) ]);
                ("worktree", jobj [ ("directory", jstr "~/wt1") ]) ] };
      Config_load.Integration
        { integration_id = "int1"; organization = Some "org";
          info =
            cfg
              [ ("media",
                 jobj
                   [ ("image",
                      jobj
                        [ ("max_width", jnum 200);
                          ("max_height", jnum 300) ]) ]) ] };
      Config_load.Directory (fix ^ "/cfgdir");
      Config_load.Wellknown
        { integration_id = "wk1";
          info =
            cfg ~shell:"/bin/last"
              [ ("media",
                 jobj [ ("image", jobj [ ("max_height", jnum 400) ]) ]);
                ("watcher", jobj [ ("ignore", Json.Array [ jstr "c" ]) ]);
                ("worktree", jobj [ ("directory", jstr "rel/wt") ]) ] } ]
  in
  p "wire_observer_kinds"
    (String.concat ","
       (List.map
          (function
            | Config_observers.Document _ -> "doc"
            | Config_observers.Integration_document _ -> "intdoc"
            | Config_observers.Directory p -> "dir:" ^ p)
          (Config_wire.observer_entries e1)));
  let t =
    Config_wire.create ~paths ~directory:(fix ^ "/proj/sub")
      ~project_id:"pid1" ~entries:e1
  in
  show "wire_create_git" t;
  p "wire_snap_fields"
    (Printf.sprintf "dir=%s proj=%s data=%s pid=%s vcs=%b local=%b"
       t.snapshot.Snapshot.directory t.snapshot.project_directory
       t.snapshot.data t.snapshot.project_id t.snapshot.vcs_git
       t.snapshot.local);
  p "wire_tool_dir" t.tool_output.Tool_output.directory;
  Config_observers.websearch_add t.websearch "prov1" "Provider One";
  show "wire_after_add_provider" t;
  let e2 =
    [ Config_load.Document
        { path = None;
          info =
            cfg
              [ ("media",
                 jobj [ ("image", jobj [ ("max_height", jnum 999) ]) ]);
                ("compaction", jobj [ ("background", Json.Bool true) ]) ] } ]
  in
  let fired = ref [] in
  t.subscribers := (fun () -> fired := "extra1" :: !fired) :: !(t.subscribers);
  t.subscribers := (fun () -> fired := "extra2" :: !fired) :: !(t.subscribers);
  Config_wire.reload t e2;
  show "wire_reload_sparse" t;
  p "wire_fired_providers"
    (Printf.sprintf "fired=[%s] providers=%s"
       (String.concat "," !fired)
       (String.concat ","
          (List.map (fun (a, b) -> a ^ "=" ^ b)
             (Config_observers.websearch_providers t.websearch))));
  let e3 =
    [ Config_load.Document
        { path = None;
          info =
            cfg ~snapshots:true
              [ ("websearch", Json.Bool false);
                ("watcher", jobj [ ("ignore", Json.Array []) ]);
                ("worktree", jobj [ ("directory", jstr "") ]) ] };
      Config_load.Document
        { path = None;
          info =
            cfg [ ("worktree", jobj [ ("directory", jstr "/abs/wt") ]) ] } ]
  in
  Config_wire.reload t e3;
  show "wire_reload_e3" t;
  (* observe refresh: mutate current, fire observe subscriber
     (tail of the prepend list); loaded re-reads, domains not reapplied *)
  t.current :=
    [ Config_load.Document
        { path = None; info = cfg ~shell:"/bin/sneaky" [] } ];
  (match List.rev !(t.subscribers) with
   | refresh :: _ -> refresh ()
   | [] -> ());
  show "wire_after_refresh" t;
  let t2 =
    Config_wire.create ~paths ~directory:(fix ^ "/plain")
      ~project_id:"pid2" ~entries:[]
  in
  show "wire_create_plain_empty" t2;
  p "wire_is_git"
    (Printf.sprintf "root=%b proj=%b plain=%b"
       (System_prompt.is_git_directory "/")
       (System_prompt.is_git_directory (fix ^ "/proj/sub"))
       (System_prompt.is_git_directory (fix ^ "/plain")));
  let remaining =
    Sys.readdir (fix ^ "/data/tool-output") |> Array.to_list
    |> List.sort String.compare
  in
  p "wire_remaining" (String.concat "," remaining)
