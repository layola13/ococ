(* Slice 12 oracle probe: private_executable / file_mutation /
   keyed_mutex / live_overlay / config_watch edge semantics. *)
let show label s = Printf.printf "%s=%s\n" label s
let showb label b = Printf.printf "%s=%b\n" label b
let showi label i = Printf.printf "%s=%d\n" label i
let attempt label f =
  match f () with
  | v -> show label ("ok:" ^ v)
  | exception Failure m -> show label ("failure:" ^ m)
  | exception Unix.Unix_error (e, fn, arg) ->
      show label
        (Printf.sprintf "unix:%s:%s:%s" (Unix.error_message e) fn arg)
  | exception Sys_error m -> show label ("sys:" ^ m)
  | exception exn -> show label ("exn:" ^ Printexc.to_string exn)

let rm_rf path =
  ignore (Sys.command ("rm -rf " ^ Filename.quote path))

let () =
  Unix.chdir "/tmp";
  (* config_watch contains / plan / inputs *)
  let open Config_watch in
  show "globs" (String.concat "," ignore_globs);
  List.iter
    (fun (a, b) -> showb (Printf.sprintf "contains %S %S" a b) (contains a b))
    [
      ("/a", "/a"); ("/a", "/a/b"); ("/a", "/ab"); ("/", "/x");
      ("/", "/"); ("/a/", "/a/b"); ("/a//", "/a"); ("a", "a/b");
      ("/a/b", "/a"); ("/a/./b", "/a/b/c"); ("/a/../b", "/b/c");
      ("", "/tmp"); ("/A", "/a/b");
    ];
  let src : Config_discovery.sources =
    {
      system = Some ("/etc/opencode", false);
      global = Some "/home/u/.config/opencode";
      explicit = Some "/x/my.json";
      direct = [ "/proj/opencode.json"; "/proj/sub/opencode.jsonc" ];
      project = [ ("/proj/.opencode", true); ("/proj/sub/.opencode", false) ];
      claude = [ "/home/u/.claude"; "/proj/.claude" ];
      agents = [ "/proj/.agents" ];
    }
  in
  let show_target = function
    | Directory { path; ignore } ->
        "dir:" ^ path ^ ":" ^ String.concat "," ignore
    | Entries { path; names } -> "ent:" ^ path ^ ":" ^ String.concat "," names
  in
  List.iter (fun t -> show "plan" (show_target t)) (plan src);
  (* dup targets / repeated parent order *)
  let src2 =
    { src with
      system = None; global = Some "/g"; explicit = None;
      direct = [ "/g/a.json"; "/h/b.json"; "/g/c.json"; "/h/a.json"; "/g/a.json" ];
      project = [ ("/g", true); ("/g", true) ];
      claude = []; agents = [];
    }
  in
  List.iter (fun t -> show "plan2" (show_target t)) (plan src2);
  let empty : Config_discovery.sources =
    { system = None; global = None; explicit = None; direct = [];
      project = []; claude = []; agents = [] }
  in
  showi "plan_empty" (List.length (plan empty));
  let inp = inputs src [ "/ref/AGENTS.md"; "rel.md" ] in
  List.iter
    (fun f -> showb ("inputs " ^ f) (inp f))
    [
      "/etc/opencode"; "/ETC/OPENCODE/opencode.json";
      "/home/u/.config/opencode/opencode.jsonc"; "/proj/.opencode";
      "/proj/.opencode/opencode.json"; "/proj/sub/.opencode/opencode.json";
      "/proj/opencode.json"; "/x/my.json"; "/ref/agents.md"; "REL.md";
      "/proj/.claude"; "/nope.json"; "/proj/.opencode/other.json";
    ];
  let inp2 = inputs ~real_path:(fun p -> "/real" ^ p) src [ "/ref/a.md" ] in
  showb "inputs_real" (inp2 "/REAL/ref/a.md");
  showb "inputs_ref" (inp2 "/ref/a.md");

  (* file_mutation key_of *)
  List.iter
    (fun p -> show ("key " ^ p) (File_mutation.key_of p))
    [
      "/a/b"; "/a/./b"; "/a/../b"; "/../a"; "/a/../../b"; "/";
      "/a//b///c/"; "rel/path"; "./x"; "../x"; ""; "."; "..";
      "/a/b/.."; "/a/b/../..";
    ];
  (* reentry + exception release *)
  show "fm_reentry"
    (File_mutation.with_path "/tmp/fm1" (fun () ->
         File_mutation.with_lock [ "/tmp/fm1"; "/tmp/./fm1"; "/tmp/fm2" ]
           (fun () -> "inner")));
  attempt "fm_exn" (fun () ->
      File_mutation.with_path "/tmp/fm1" (fun () -> failwith "boom"));
  show "fm_after_exn" (File_mutation.with_path "/tmp/fm1" (fun () -> "again"));
  (* contention: other thread blocks until release *)
  let order = ref [] in
  let mu = Mutex.create () in
  let push s = Mutex.lock mu; order := s :: !order; Mutex.unlock mu in
  let started = ref false in
  let t =
    Thread.create
      (fun () ->
        File_mutation.with_path "/tmp/fm3" (fun () ->
            push "holder-in";
            started := true;
            Thread.delay 0.2;
            push "holder-out"))
      ()
  in
  while not !started do Thread.delay 0.01 done;
  File_mutation.with_path "/tmp/./fm3" (fun () -> push "waiter-in");
  Thread.join t;
  show "fm_order" (String.concat "," (List.rev !order));

  (* partial hold: waiter sorted [/tmp/fmA;/tmp/fmB] blocks on
     fmB while holding fmA; third on fmA queues behind *)
  let holder_release = ref false in
  let holder_in = ref false in
  let th =
    Thread.create
      (fun () ->
        File_mutation.with_path "/tmp/fmB" (fun () ->
            holder_in := true;
            while not !holder_release do Thread.delay 0.01 done))
      ()
  in
  while not !holder_in do Thread.delay 0.01 done;
  let waiter_done = ref false in
  let tw =
    Thread.create
      (fun () ->
        File_mutation.with_lock [ "/tmp/fmB"; "/tmp/fmA" ] (fun () ->
            push "waiter2-in");
        waiter_done := true)
      ()
  in
  Thread.delay 0.15;
  let third_done = ref false in
  let tt =
    Thread.create
      (fun () ->
        File_mutation.with_path "/tmp/fmA" (fun () -> push "third-in");
        third_done := true)
      ()
  in
  Thread.delay 0.15;
  showb "fm_partial_waiter_done" !waiter_done;
  showb "fm_partial_third_done" !third_done;
  holder_release := true;
  Thread.join th; Thread.join tw; Thread.join tt;
  show "fm_partial_order" (String.concat "," (List.rev !order));
  (* keyed_mutex *)
  let km = Keyed_mutex.make () in
  showi "km_size0" (Keyed_mutex.size km);
  show "km_with" (Keyed_mutex.with_lock km "a" (fun () -> "v"));
  showi "km_size_after" (Keyed_mutex.size km);
  attempt "km_exn" (fun () ->
      Keyed_mutex.with_lock km "a" (fun () -> failwith "x"));
  showi "km_size_exn" (Keyed_mutex.size km);
  (* FIFO queue + cancel *)
  let events = ref [] in
  let push2 s = Mutex.lock mu; events := s :: !events; Mutex.unlock mu in
  Keyed_mutex.acquire km "k";
  let waiter name =
    Thread.create
      (fun () ->
        match Keyed_mutex.with_lock km "k" (fun () -> push2 (name ^ "-in")) with
        | () -> push2 (name ^ "-done")
        | exception Keyed_mutex.Interrupted -> push2 (name ^ "-interrupted"))
      ()
  in
  let w1 = waiter "w1" in
  Thread.delay 0.05;
  let w2 = waiter "w2" in
  Thread.delay 0.05;
  showi "km_size_queued" (Keyed_mutex.size km);
  showb "km_cancel_w2" (Keyed_mutex.cancel_waiter km "k" (Thread.id w2));
  showb "km_cancel_again" (Keyed_mutex.cancel_waiter km "k" (Thread.id w2));
  showb "km_cancel_holder" (Keyed_mutex.cancel_waiter km "k" (Thread.id (Thread.self ())));
  showb "km_cancel_missing" (Keyed_mutex.cancel_waiter km "nope" 99999);
  Thread.delay 0.05;
  Keyed_mutex.release km "k";
  Thread.join w1; Thread.join w2;
  show "km_events" (String.concat "," (List.rev !events));
  showi "km_size_end" (Keyed_mutex.size km);
  (* release unknown key: no-op *)
  Keyed_mutex.release km "ghost";
  showi "km_size_ghost" (Keyed_mutex.size km);
  (* owner re-acquire quirk (probe2) *)
  Keyed_mutex.acquire km "k";
  Keyed_mutex.acquire km "k";
  showi "km_reacquire_size" (Keyed_mutex.size km);
  Keyed_mutex.release km "k";
  showi "km_reacquire_rel1" (Keyed_mutex.size km);
  Keyed_mutex.acquire km "k";
  showi "km_reacquire2_size" (Keyed_mutex.size km);
  Keyed_mutex.release km "k";
  showi "km_reacquire_rel2" (Keyed_mutex.size km);
  Keyed_mutex.release km "k";
  showi "km_reacquire_rel3" (Keyed_mutex.size km);

  (* live_overlay *)
  let base id : Message.base =
    { id; metadata = None; time_created = 1L }
  in
  let assistant id content : Message.t =
    Message.Assistant
      {
        base = base id; agent = "a";
        model = { id = "m"; providerID = "p"; variant = None };
        credentialID = None; content; snapshot = None; finish = None;
        rawFinish = None; native = None; cost = None; tokens = None;
        error = None; retry = None; time_first_token = None;
        time_streamed = None; time_completed = None;
      }
  in
  let texts msg =
    match msg with
    | Message.Assistant m ->
        String.concat "|"
          (List.map
             (function
               | Message.Text t -> "T:" ^ t.text
               | Message.Reasoning r -> "R:" ^ r.text
               | Message.Tool t -> "tool:" ^ t.id
               | Message.Compaction_part _ -> "C")
             m.content)
    | _ -> "other"
  in
  let msg =
    assistant "m1"
      [
        Message.Text { text = "first"; native = None };
        Message.Reasoning
          { text = "think"; native = None; time_created = None;
            time_completed = None };
        Message.Text { text = "second"; native = None };
      ]
  in
  show "live_none" (texts (Live_overlay.Live_text.overlay msg));
  Live_overlay.Live_text.append "m1" "delta";
  show "live_append_no_set" (texts (Live_overlay.Live_text.overlay msg));
  Live_overlay.Live_text.set "m1" "LIVE";
  show "live_set" (texts (Live_overlay.Live_text.overlay msg));
  Live_overlay.Live_text.append "m1" "+more";
  show "live_append" (texts (Live_overlay.Live_text.overlay msg));
  Live_overlay.Live_text.clear "m1";
  show "live_clear" (texts (Live_overlay.Live_text.overlay msg));
  let msg_notext =
    assistant "m2"
      [ Message.Reasoning
          { text = "r"; native = None; time_created = None;
            time_completed = None } ]
  in
  Live_overlay.Live_text.set "m2" "X";
  show "live_notext" (texts (Live_overlay.Live_text.overlay msg_notext));
  let user : Message.t =
    Message.User
      { base = base "m1"; text = "hi"; files = None; agents = None;
        skills = None }
  in
  Live_overlay.Live_text.set "m1" "Y";
  show "live_user" (texts (Live_overlay.Live_text.overlay user));
  Live_overlay.Live_text.clear "m1"; Live_overlay.Live_text.clear "m2";
  (* metadata merge *)
  let show_fields fs =
    String.concat ","
      (List.map
         (fun (k, v) -> k ^ "=" ^ (match v with Message.Int i -> string_of_int i | _ -> "?"))
         fs)
  in
  show "merge"
    (show_fields
       (Live_overlay.Live_tool_metadata.merge
          [ ("a", Message.Int 1); ("b", Message.Int 2); ("a", Message.Int 3) ]
          [ ("b", Message.Int 20); ("c", Message.Int 30); ("b", Message.Int 21) ]));
  show "merge_empty" (show_fields (Live_overlay.Live_tool_metadata.merge [] []));
  let tool id state : Message.assistant_content =
    Message.Tool
      { id; name = "n"; executed = None; native = None; state;
        time_created = 0L; time_ran = None; time_completed = None }
  in
  let running meta =
    Message.Running { input = []; metadata = meta; data = None }
  in
  let msg3 =
    assistant "m3"
      [
        tool "c1" (running [ ("x", Message.Int 1) ]);
        tool "c2" (Message.Streaming { input = "" });
        tool "c3"
          (Message.Completed
             { input = []; content = []; metadata = Some [] });
      ]
  in
  let metas msg =
    match msg with
    | Message.Assistant m ->
        String.concat "|"
          (List.map
             (function
               | Message.Tool t -> (
                   match t.state with
                   | Message.Running s -> t.id ^ ":run:" ^ show_fields s.metadata
                   | Message.Streaming _ -> t.id ^ ":stream"
                   | Message.Completed _ -> t.id ^ ":done"
                   | Message.Error _ -> t.id ^ ":err")
               | _ -> "?")
             m.content)
    | _ -> "other"
  in
  Live_overlay.Live_tool_metadata.set "m3" "c1" [ ("y", Message.Int 2) ];
  Live_overlay.Live_tool_metadata.set "m3" "c2" [ ("y", Message.Int 3) ];
  Live_overlay.Live_tool_metadata.set "m3" "c3" [ ("y", Message.Int 4) ];
  show "meta_overlay" (metas (Live_overlay.Live_tool_metadata.overlay msg3));
  Live_overlay.Live_tool_metadata.clear ~call_id:"c1" "m3";
  show "meta_clear_one" (metas (Live_overlay.Live_tool_metadata.overlay msg3));
  Live_overlay.Live_tool_metadata.clear ~call_id:"nope" "m3";
  Live_overlay.Live_tool_metadata.clear "m3";
  show "meta_clear_all" (metas (Live_overlay.Live_tool_metadata.overlay msg3));

  (* private_executable with real FS *)
  let root = "/tmp/xhj_rattle12_priv" in
  rm_rf root;
  let bytes = "hello-exe\x00\xff" in
  let sha = Private_executable.sha256 bytes in
  show "sha" sha;
  let reads = ref 0 in
  let read () = incr reads; bytes in
  attempt "install1" (fun () ->
      Private_executable.install ~root ~name:"tool" ~version:"1.2"
        ~sha256:sha ~read ());
  showi "reads1" !reads;
  let dest = root ^ "/1.2-" ^ String.sub sha 0 16 ^ "/tool" in
  showb "dest_exists" (Sys.file_exists dest);
  showi "dest_perm" ((Unix.stat dest).Unix.st_perm);
  showi "root_perm" ((Unix.stat root).Unix.st_perm);
  showi "dir_perm"
    ((Unix.stat (Filename.dirname dest)).Unix.st_perm);
  attempt "install_cached" (fun () ->
      Private_executable.install ~root ~name:"tool" ~version:"1.2"
        ~sha256:sha ~read ());
  showi "reads_cached" !reads;
  (* corrupt cache *)
  let oc = open_out_bin dest in output_string oc "corrupt"; close_out oc;
  attempt "install_corrupt" (fun () ->
      Private_executable.install ~root ~name:"tool" ~version:"1.2"
        ~sha256:sha ~read ());
  attempt "install_replace" (fun () ->
      Private_executable.install ~replace_invalid:true ~root ~name:"tool"
        ~version:"1.2" ~sha256:sha ~read ());
  showi "reads_replace" !reads;
  (* embedded mismatch *)
  attempt "install_bad_embedded" (fun () ->
      Private_executable.install ~root ~name:"tool2" ~version:"9"
        ~sha256:(String.make 64 '0') ~read ());
  (* win32 name *)
  attempt "install_win" (fun () ->
      Private_executable.install ~platform:"win32" ~root ~name:"tool"
        ~version:"2" ~sha256:sha ~read ());
  (* short sha: dir suffix min 16 *)
  attempt "install_short_sha" (fun () ->
      Private_executable.install ~root ~name:"t" ~version:"v"
        ~sha256:"abc" ~read ());
  (* symlink root / file root *)
  Unix.symlink root "/tmp/xhj_rattle12_link";
  attempt "install_symlink_root" (fun () ->
      Private_executable.install ~root:"/tmp/xhj_rattle12_link" ~name:"tool"
        ~version:"1.2" ~sha256:sha ~read ());
  let oc = open_out_bin "/tmp/xhj_rattle12_file" in close_out oc;
  attempt "install_file_root" (fun () ->
      Private_executable.install ~root:"/tmp/xhj_rattle12_file" ~name:"tool"
        ~version:"1" ~sha256:sha ~read ());
  (* destination is a directory *)
  let root2 = "/tmp/xhj_rattle12_priv2" in
  rm_rf root2;
  Unix.mkdir root2 0o755;
  let dir2 = root2 ^ "/1-" ^ String.sub sha 0 16 in
  Unix.mkdir dir2 0o755;
  Unix.mkdir (dir2 ^ "/tool") 0o755;
  attempt "install_dest_dir" (fun () ->
      Private_executable.install ~root:root2 ~name:"tool" ~version:"1"
        ~sha256:sha ~read ());
  attempt "install_dest_dir_replace" (fun () ->
      Private_executable.install ~replace_invalid:true ~root:root2
        ~name:"tool" ~version:"1" ~sha256:sha ~read ());
  (* nested root creation *)
  attempt "install_nested" (fun () ->
      Private_executable.install ~root:"/tmp/xhj_rattle12_a/b/c" ~name:"tool"
        ~version:"1" ~sha256:sha ~read ());
  showi "nested_perm" ((Unix.stat "/tmp/xhj_rattle12_a/b").Unix.st_perm);
  let leftovers =
    Sys.readdir (Filename.dirname dest) |> Array.to_list |> List.sort compare
  in
  show "priv_leftovers" (String.concat "," leftovers);
  show "priv_content" (Private_executable.sha256 (Private_executable.read_file dest));
  rm_rf root; rm_rf root2; rm_rf "/tmp/xhj_rattle12_a";
  Sys.remove "/tmp/xhj_rattle12_link"; Sys.remove "/tmp/xhj_rattle12_file"
