(* par629: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   feature-plugins/sidebar/{context,footer,limit,mcp,todo}.tsx,
   routes/session/{sidebar,form}.tsx, component/patch-diff.tsx,
   feature-plugins/system/diff-viewer{,-file-menu,-file-tree,
   -file-tree-utils,-image}.tsx, ui/{layout,select-controller,
   locale}.ts, util/{diff,form,permission,session,todo,
   connected-provider,usage-limits}.ts and their tests, and
   mini/{catalog,form,permission,prompt,session,variant}.shared.ts,
   mini/{footer.command,footer.form,footer.menu,footer.width,mono,
   runtime.queue,splash,verbosity}.ts(x), plus the cli-rs twins
   (frame/layout.rs, sidebar_*.rs, ui/{form,diff,permission}.rs,
   mini prompt/parts.rs, footers/{form,permission,menu,panel,
   subagent}.rs) the earlier rescans aligned to where TS and
   cli-rs diverge).

   No provable gap found this pass beyond the divergences the
   earlier rescans already aligned to the cli-rs twins; the probes
   below pin behaviour those rescans had not locked:
   - sidebar clamp_pane_width (frame/layout.rs: the 24-or-half
     floor, the half/total-44 ceiling, tiny totals) and the
     onboarding card's exact 42-cell wrap at terminal height 22
     (footer.tsx padding/icon/gap geometry, connect row);
   - diff tree visible rows with and without the help footer
     (diff-viewer-file-tree.tsx top edge/header/margin/padding
     and the footer box) and truncate_directory_chain keeping an
     empty segment once it fits the budget;
   - mini menu_reveal clamping (ui/select-controller.ts
     reconcileSelection + revealSelectionOffset), the prompt
     queue's closed/shell/file/local-command edges
     (runtime.queue.ts submit/drain/close), exit-command trim
     following the cli-rs Rust whitespace set, form_from_entries
     JS key order (array-index keys first, "01" and 2^32-1 are
     string keys, duplicates keep first position/last value),
     and form_sync keeping state only for the same form id;
   - session form active_fields (external always shows even with
     a failing when, an unknown type never shows and never feeds
     a later when -- the cli-rs visible_fields ruling),
     scalar_text/text_for rendering, parse_rust_float's grammar
     (significand/exponent/inf/nan, underscores and hex
     rejected), and remove_answer clearing the error. *)

open Ocaml_opencode_lib
module S = Mini_service
module F = Tui_feature
module P = Form_present

let check name cond = if not cond then failwith ("par629: " ^ name)

(* --- sidebar: pane clamp, onboarding card geometry --- *)

let () =
  let clamp = Tui_sidebar.clamp_pane_width in
  (* frame/layout.rs clamp_pane_width: floor min(24, half),
     ceiling max(half, total - 44) *)
  check "pane clamp wide keeps width" (clamp 150 200 = 150);
  check "pane clamp content minimum ceiling" (clamp 100 120 = 76);
  check "pane clamp half ceiling" (clamp 100 80 = 40);
  check "pane clamp floor 24" (clamp 10 80 = 24);
  check "pane clamp floor is half when narrow" (clamp 10 30 = 15);
  check "pane clamp tiny total" (clamp 0 1 = 1 && clamp 50 2 = 1);
  check "pane clamp negative width floors" (clamp (-5) 120 = 24);
  (* footer.tsx onboarding card inside the 42-cell sidebar:
     padding 2, icon + gap, inner text 32 cells *)
  let sidebar =
    Tui_sidebar.create_sidebar ~onboarding:true ~color_enabled:false ()
  in
  let lines = Tui_sidebar.onboarding_lines ~width:42 ~height:22 sidebar in
  check "onboarding card row count" (List.length lines = 12);
  check "onboarding card every row 42 cells"
    (List.for_all (fun line -> Tui.text_width line = 42) lines);
  check "onboarding card exact wrap"
    (List.map P.rust_trim lines
    = [
        "";
        "\u{2b16} Getting started" ^ String.make 16 ' ' ^ "\u{2715}";
        "";
        "OpenCode includes free models so";
        "you can start immediately.";
        "";
        "Connect from 75+ providers to";
        "use other models, including";
        "Claude, GPT, Gemini etc";
        "";
        "Connect provider" ^ String.make 8 ' ' ^ "/connect";
        "";
      ])

(* --- diff: tree visible rows, directory chain empty segment --- *)

let () =
  let rows = F.diff_tree_visible_rows in
  check "tree rows no help" (rows ~height:10 ~help:false = 6);
  check "tree rows help footer" (rows ~height:10 ~help:true = 3);
  check "tree rows floor at zero"
    (rows ~height:4 ~help:false = 0
    && rows ~height:7 ~help:true = 0
    && rows ~height:8 ~help:true = 1
    && rows ~height:0 ~help:false = 0);
  (* truncateDirectoryChain walks segments from the end and
     stops at the first that does not fit; an empty segment is
     kept (as a doubled slash) once its separator fits *)
  check "chain empty segment dropped over budget"
    (F.truncate_directory_chain "aa//cccc" 6 = "\u{2026}/cccc");
  check "chain empty segment kept at budget"
    (F.truncate_directory_chain "aa//cccc" 7 = "\u{2026}//cccc");
  check "chain exact segment budget"
    (F.truncate_directory_chain "aa/bb/cc" 7 = "\u{2026}/bb/cc"
    && F.truncate_directory_chain "aa/bb/cc" 6 = "\u{2026}/cc")

(* --- mini: menu reveal, queue edges, exit trim, form entries --- *)

let () =
  let menu : S.menu_state = { selected = 0; offset = 0; limit = 8 } in
  let reveal state count index =
    let next = S.menu_reveal state count index in
    (next.selected, next.offset)
  in
  check "reveal last page" (reveal menu 20 19 = (19, 12));
  check "reveal just below window" (reveal menu 20 8 = (8, 1));
  check "reveal negative clamps" (reveal menu 20 (-5) = (0, 0));
  check "reveal past end clamps" (reveal menu 20 100 = (19, 12));
  check "reveal above window pulls offset"
    (reveal { menu with offset = 10 } 20 5 = (5, 5));
  check "reveal empty count" (reveal menu 0 3 = (0, 0));
  (* runtime.queue.ts submit: closed beats the exit command, a
     shell exit word is an ordinary shell prompt, an empty
     prompt with a file part still admits, an empty shell
     prompt never does, and a queued shell local command does
     not block admission *)
  let idle = S.empty_queue in
  let running = { idle with active = Some (S.prompt "turn") } in
  check "queue closed ignores exit"
    (S.submit_decision { idle with closed = true } (S.prompt "/exit")
    = S.Ignore);
  check "queue shell exit enqueues"
    (S.submit_decision idle (S.prompt ~shell:true "/exit") = S.Enqueue);
  check "queue empty with file admits"
    (S.submit_decision running (S.prompt ~has_file:true "")
    = S.Admit S.Steer);
  check "queue empty shell with file ignores"
    (S.submit_decision running (S.prompt ~shell:true ~has_file:true "")
    = S.Ignore);
  check "queue explicit queue delivery"
    (S.submit_decision running (S.prompt ~delivery:S.Queue "next")
    = S.Admit S.Queue);
  check "queue queued shell local does not block"
    (S.submit_decision
       { running with queued = [ S.prompt ~shell:true "/new" ] }
       (S.prompt "hi")
    = S.Admit S.Steer);
  check "queue can_queue local words"
    (not (S.can_queue (S.prompt "/exit"))
    && not (S.can_queue (S.prompt " /NEW "))
    && not (S.can_queue (S.prompt "/compact")));
  check "queue drain status shell local is sending"
    (S.drain_status (S.prompt ~shell:true "/compact") = "sending prompt"
    && S.drain_status (S.prompt "/compact") = "compacting session");
  let closed =
    { idle with closed = true; queued = [ S.prompt "/new" ] }
  in
  let after, drained = S.drain_next closed in
  check "queue drain closed keeps queue"
    (drained = None && List.length after.queued = 1);
  (* cli-rs mini prompt/parts.rs is_exit: Rust trim (NEL counts,
     FEFF does not) and lowercase *)
  check "exit command rust trim"
    (Mini.is_exit_command "\u{85}/EXIT\u{85}"
    && not (Mini.is_exit_command "\u{feff}/exit")
    && Mini.is_new_command "\u{a0}/New\u{3000}");
  (* Object.fromEntries key order over form answers *)
  let entries =
    S.form_from_entries
      [
        ("b", S.Str "b");
        ("01", S.Str "leading zero");
        ("4294967295", S.Str "not an index");
        ("2", S.Str "first");
        ("0", S.Str "zero");
        ("4294967294", S.Str "last index");
        ("a", S.Str "a");
        ("2", S.Str "last");
      ]
  in
  check "form entries js key order"
    (List.map fst entries
    = [ "0"; "2"; "4294967294"; "b"; "01"; "4294967295"; "a" ]
    && List.assoc_opt "2" entries = Some (S.Str "last"));
  (* form_sync: same id keeps the in-progress state, a new id
     starts from the new form's defaults *)
  let form id : S.form =
    {
      id;
      session_id = "s";
      fields =
        [
          S.form_field ~default:(S.Str "dflt") ~key:"a" S.F_string;
          S.form_field ~key:"b" S.F_boolean;
        ];
    }
  in
  let state = { (S.form_create (form "f1")) with field = 1 } in
  check "form sync same id keeps state"
    ((S.form_sync state (form "f1")).field = 1);
  let synced = S.form_sync state (form "f2") in
  check "form sync new id recreates"
    (synced.field = 0
    && List.assoc_opt "a" synced.answers = Some (S.Str "dflt"))

(* --- session form: active fields, scalar text, float grammar --- *)

let () =
  let field ?default ?options ?when_ ?url key type_ =
    P.make_field ?default ?options ?when_ ?url ~key type_
  in
  let cond key value : P.when_condition =
    { when_key = key; when_op = "eq"; when_value = Json.String value }
  in
  check "known types"
    (List.for_all P.known_type
       [ "string"; "number"; "integer"; "boolean"; "multiselect"; "external" ]
    && not (P.known_type "date")
    && not (P.known_type ""));
  (* external always shows (form.tsx fields memo returns before
     the when check); an unknown type never shows and its stored
     answer never feeds a later field's when (cli-rs
     visible_fields) *)
  let view =
    P.create_view ~title:"Q"
      ~fields:
        [
          field ~when_:[ cond "a" "yes" ] ~url:"https://example.com" "e"
            "external";
          field ~default:(Json.String "x") "u" "mystery";
          field ~when_:[ cond "u" "x" ] "b" "string";
          field "a" "string";
        ]
  in
  let view =
    {
      view with
      answers = [ ("a", Json.String "no"); ("u", Json.String "x") ];
    }
  in
  check "active external bypass, unknown dropped"
    (List.map (fun (f : P.field) -> f.key) (P.active_fields view)
    = [ "e"; "a" ]);
  check "unknown default carries no initial answer"
    (P.answer_of
       (P.create_view ~title:"Q"
          ~fields:[ field ~default:(Json.String "x") "u" "mystery" ])
       "u"
    = None);
  (* formDisplayValue label fallback String(item) *)
  check "scalar text js printing"
    (P.scalar_text (Json.Number "1e2") = "100"
    && P.scalar_text (Json.Number "1.50") = "1.5"
    && P.scalar_text (Json.Bool true) = "true"
    && P.scalar_text (Json.String "x") = "x"
    && P.scalar_text Json.Null = ""
    && P.scalar_text (Json.Array []) = "");
  let text_field = field "t" "string" in
  let view = P.create_view ~title:"Q" ~fields:[ text_field ] in
  let with_answer value = { view with answers = [ ("t", value) ] } in
  check "text_for array answer"
    (P.text_for
       (with_answer
          (Json.Array
             [ Json.Number "1e2"; Json.Bool true; Json.String "x" ]))
       text_field
    = "100, true, x");
  check "text_for empty array"
    (P.text_for (with_answer (Json.Array [])) text_field = "(none)");
  check "text_for custom draft wins, empty falls back"
    (P.text_for
       {
         (with_answer (Json.String "committed")) with
         custom = [ ("t", "draft") ];
       }
       text_field
    = "draft"
    && P.text_for
         {
           (with_answer (Json.String "committed")) with
           custom = [ ("t", "") ];
         }
         text_field
       = "committed");
  (* Rust f64 FromStr grammar for number commits *)
  let parse = P.parse_rust_float in
  check "rust float significands"
    (parse "+.5" = Some 0.5 && parse "5." = Some 5.
    && parse "5.e3" = Some 5000. && parse ".e3" = None
    && parse "." = None && parse "e3" = None);
  check "rust float rejects hex and underscores"
    (parse "0x10" = None && parse "1_000" = None && parse "1e" = None
    && parse " 1" = None && parse "1 " = None);
  check "rust float inf and nan words"
    (parse "inf" = Some Float.infinity
    && parse "-Infinity" = Some Float.neg_infinity
    && (match parse "+NaN" with
        | Some value -> Float.is_nan value
        | None -> false));
  let view =
    {
      (P.create_view ~title:"Q"
         ~fields:[ field "a" "string"; field "b" "string" ])
      with
      answers = [ ("a", Json.String "1"); ("b", Json.String "2") ];
      error = "stale";
    }
  in
  let removed = P.remove_answer view "a" in
  check "remove answer clears error"
    (removed.answers = [ ("b", Json.String "2") ] && removed.error = "")

let () = print_endline "par629 ok"
