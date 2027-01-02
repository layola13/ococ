(* Probe: config_wire semantics (slice 20). *)
let cfg ?shell ?snapshots extra : Config.t = { shell; snapshots; extra }
let jobj fields = Json.Object fields
let jstr s = Json.String s
let jnum n = Json.Number (string_of_int n)

let show label (t : Config_wire.t) =
  Printf.printf
    "%s shell=%s snap_enabled=%b snap_flag=%b limits=%d/%d ws_sel=%s \
     image=%s/%s/%s/%s comp=%s/%s/%s/%s watcher=[%s] worktree=%s \
     entries=%d current=%d loaded=%d subs=%d home=%s dir=%s\n"
    label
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
    (List.length !(t.subscribers)) t.home t.directory

let () =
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
                          ("max_height", jnum 300) ]) ]);
                ("shell", jstr "ignored-extra") ] };
      Config_load.Directory (fix ^ "/cfgdir");
      Config_load.Wellknown
        { integration_id = "wk1";
          info =
            cfg ~shell:"/bin/last"
              [ ("watcher", jobj [ ("ignore", Json.Array [ jstr "c" ]) ]);
                ("worktree", jobj [ ("directory", jstr "rel/wt") ]) ] } ]
  in
  Printf.printf "observer_kinds=%s\n"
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
  show "create_git" t;
  Printf.printf "snap_fields dir=%s proj=%s data=%s pid=%s vcs=%b local=%b\n"
    t.snapshot.Snapshot.directory t.snapshot.project_directory
    t.snapshot.data t.snapshot.project_id t.snapshot.vcs_git
    t.snapshot.local;
  Printf.printf "tool_dir=%s\n" t.tool_output.Tool_output.directory;
  Config_observers.websearch_add t.websearch "prov1" "Provider One";
  show "after_add_provider" t;
  (* reload: most keys removed, partial image/compaction *)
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
  t.subscribers := (fun () -> fired := "extra" :: !fired) :: !(t.subscribers);
  Config_wire.reload t e2;
  show "reload_sparse" t;
  Printf.printf "fired=[%s] providers=%s\n" (String.concat "," !fired)
    (String.concat ","
       (List.map (fun (a, b) -> a ^ "=" ^ b)
          (Config_observers.websearch_providers t.websearch)));
  (* reload: watcher empty, worktree empty/abs, websearch false *)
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
  show "reload_e3" t;
  (* non-git directory *)
  let t2 =
    Config_wire.create ~paths ~directory:(fix ^ "/plain")
      ~project_id:"pid2" ~entries:[]
  in
  show "create_plain_empty" t2;
  (* root directory is_git walk terminates *)
  Printf.printf "is_git_root=%b is_git_proj=%b is_git_plain=%b\n"
    (System_prompt.is_git_directory "/")
    (System_prompt.is_git_directory (fix ^ "/proj/sub"))
    (System_prompt.is_git_directory (fix ^ "/plain"));
  (* remaining tool-output files after cleanup in create *)
  let remaining =
    Sys.readdir (fix ^ "/data/tool-output") |> Array.to_list
    |> List.sort String.compare
  in
  Printf.printf "remaining=[%s]\n" (String.concat "," remaining)
