(* par207: upstream 2.6.6 batch -- subagent family cost
   (sidebar/footer), reference-completion @alias server paths,
   compaction fold toggle.
   Original: client data.ts session.cost (child own, root family
   sum), sidebar/context.tsx "$ spent" + "$ subagents",
   prompt/footer.tsx core usage+total, extras cache% + "$ sub";
   prompt/reference-completion.ts resolveReferenceFile +
   serverFileURL, autocomplete insertPart file uri ?start=&end=;
   routes/session CompactionMessage fold (experimental
   compaction_fold, completed summary only, +/- disclosure,
   high verbosity opens, session.compaction.toggle). *)

open Ocaml_opencode_lib

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let entry id ?parent_id ~cost () =
  Tui_dialog.make_session_entry ~id ?parent_id ~cost ~title:id ()

let compaction id summary =
  Message.Compaction
    {
      base = Message.base ~id ();
      reason = "auto";
      status =
        Message.Compaction_completed
          {
            model = None;
            credentialID = None;
            native_messages = None;
            native_extra = [];
            summary;
            cost = Some 0.25;
            tokens = None;
          };
    }

let () =
  (* --- family cost data layer --- *)
  let root = Session.create_new () in
  let sessions =
    [
      entry root.Session.id ~cost:1.0 ();
      entry "ses_child" ~parent_id:root.Session.id ~cost:2.0 ();
      entry "ses_grand" ~parent_id:"ses_child" ~cost:3.0 ();
      entry "ses_other" ~cost:10.0 ();
      entry "ses_orphan" ~parent_id:"ses_missing" ~cost:10.0 ();
    ]
  in
  let total, sub =
    Tui_wiring.family_costs ~sessions root ~own_cost:1.5
  in
  assert (total = 6.5 && sub = 5.0);
  (* child session: own only, no subagent row *)
  let child = Session.create_new ~parentID:root.Session.id () in
  let total, sub =
    Tui_wiring.family_costs ~sessions child ~own_cost:2.0
  in
  assert (total = 2.0 && sub = 0.0);
  (* sidebar: family spent + subagents row *)
  let sidebar =
    Tui_sidebar.create_sidebar ~tokens:100 ~cost:6.5 ~subagent_cost:5.0
      ~color_enabled:false ()
  in
  let joined =
    String.concat "\n"
      (Tui_sidebar.context_section ~color:false ~width:42 sidebar)
  in
  assert (contains joined "$6.50 spent");
  assert (contains joined "$5.00 subagents");
  let sidebar =
    Tui_sidebar.create_sidebar ~tokens:100 ~cost:6.5
      ~color_enabled:false ()
  in
  let joined =
    String.concat "\n"
      (Tui_sidebar.context_section ~color:false ~width:42 sidebar)
  in
  assert (not (contains joined "subagents"));
  (* money format *)
  assert (Tui_util.money 1234.5 = "$1,234.50");
  assert (Tui_util.money 0. = "$0.00");
  (* footer: core usage + total cost, extras cache + sub *)
  let model : Message.model_ref =
    { providerID = "opencode"; id = "iceman-free"; variant = None }
  in
  let session = Session.create_new () in
  ignore
    (Session.add_message session
       (Message.assistant ~agent:"build" ~model
          ~tokens:
            {
              Message.input = 794.;
              output = 0.;
              reasoning = 0.;
              cache_read = 25666.;
              cache_write = 0.;
            }
          [ Message.Text { text = "hi"; native = None } ]));
  let tui =
    Tui.create ~context_limit:2621440 ~directory:"/tmp/proj"
      ~color_enabled:false session
  in
  let footer =
    Tui.footer_line ~color:false ~cost:(6.5, 5.0) ~show_cost:true
      ~width:160 tui
  in
  assert (contains footer "26k $6.50  97% cache  $5.00 sub");
  (* cost alone (no usage yet) still shows, replacing agents hint *)
  let empty = Session.create_new () in
  let tui =
    Tui.create ~directory:"/tmp/proj" ~color_enabled:false empty
  in
  let footer =
    Tui.footer_line ~color:false ~cost:(6.5, 5.0) ~show_cost:true
      ~width:160 tui
  in
  assert (contains footer "$6.50  $5.00 sub");
  assert (not (contains footer "agents"));

  (* --- reference @alias server paths --- *)
  let mention name path =
    {
      Tui_input.kind = Tui_input.Reference;
      name;
      start = 0;
      stop = String.length name + 1;
      text = "@" ^ name;
      path;
    }
  in
  assert
    (Prompt_attach.mention_uri (mention "home" (Some "/refs/home"))
     = "file:///refs/home");
  assert
    (Prompt_attach.mention_uri
       (mention "home/guides/intro.md"
          (Some "/refs/home/guides/intro.md"))
     = "file:///refs/home/guides/intro.md");
  assert
    (Prompt_attach.mention_uri
       (mention "home/guides/intro.md#10-20"
          (Some "/refs/home/guides/intro.md"))
     = "file:///refs/home/guides/intro.md?start=10&end=20");
  assert
    (Prompt_attach.mention_uri
       (mention "home/README.md#9-" (Some "/refs/home/README.md"))
     = "file:///refs/home/README.md?start=9");
  assert
    (Prompt_attach.mention_uri
       (mention "winref/src/app.ts"
          (Some "C:\\Users\\dev\\docs\\src\\app.ts"))
     = "file:///C:/Users/dev/docs/src/app.ts");
  assert
    (Prompt_attach.mention_uri
       (mention "unc/sub/a.md" (Some "\\\\server\\share\\docs\\sub\\a.md"))
     = "file://server/share/docs/sub/a.md");
  (* candidates carry server paths; selecting records them *)
  let dir = Filename.temp_file "par207ref" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  Unix.mkdir (Filename.concat dir "guides") 0o755;
  let oc = open_out (Filename.concat dir "guides/intro.md") in
  output_string oc "x";
  close_out oc;
  (* symlink directory inside the reference is not descended *)
  Unix.symlink "/etc" (Filename.concat dir "link");
  let candidates =
    Tui_wiring.candidates_of ~plugin_commands:[] ~directory:"/tmp"
      ~agents:[] ~commands:[]
      ~references:
        [
          {
            Tui_wiring.ref_name = "home";
            ref_path = dir;
            ref_description = Some (" " ^ dir);
            ref_hidden = false;
          };
          {
            Tui_wiring.ref_name = "secret";
            ref_path = dir;
            ref_description = None;
            ref_hidden = true;
          };
        ]
      ()
  in
  assert
    (List.map
       (fun (o : Tui_input.completion_option) -> o.value)
       candidates.references
     = [ "home" ]);
  let nested =
    List.filter
      (fun (o : Tui_input.completion_option) ->
        o.kind = Tui_input.OReference)
      candidates.files
  in
  assert
    (List.exists
       (fun (o : Tui_input.completion_option) ->
         o.value = "home/guides/intro.md"
         && o.server_path
            = Some (Filename.concat dir "guides/intro.md"))
       nested);
  assert
    (not
       (List.exists
          (fun (o : Tui_input.completion_option) ->
            contains o.value "link")
          nested));
  let input = Tui_input.of_text "@home/guides/in" in
  let input = Tui_input.refresh_autocomplete input candidates in
  let input, _ = Tui_input.step input Tui_input.Enter in
  assert (input.text = "@home/guides/intro.md ");
  (match input.mentions with
   | [ m ] ->
       assert (m.kind = Tui_input.Reference);
       assert (m.path = Some (Filename.concat dir "guides/intro.md"))
   | _ -> assert false);
  (* history entry round trip keeps the reference uri *)
  let entry_json =
    Prompt_attach.entry_to_json
      {
        Tui_input.text = input.text;
        mode = Tui_input.Normal;
        pasted = [];
        mentions = input.mentions;
        files = [];
        raw = None;
      }
  in
  assert
    (contains (Json.to_string entry_json)
       ("file://" ^ Filename.concat dir "guides/intro.md"));

  (* --- compaction fold --- *)
  let message = compaction "msg_fold" "- step one\n- step two" in
  let lines =
    Tui_message.message_lines ~color:false ~width:80 message
  in
  let joined = String.concat "\n" lines in
  assert (contains joined "Compaction");
  assert (contains joined "step one");
  assert (not (contains joined "+ Compaction"));
  (* fold on, medium: one line, + disclosure *)
  let lines =
    Tui_message.message_lines ~color:false ~compaction_fold:true
      ~verbosity:Tui_message.Medium ~width:80 message
  in
  assert (List.length lines = 1);
  assert (contains (List.hd lines) "+ Compaction");
  (* high verbosity opens by default *)
  let lines =
    Tui_message.message_lines ~color:false ~compaction_fold:true
      ~verbosity:Tui_message.High ~width:80 message
  in
  let joined = String.concat "\n" lines in
  assert (contains joined "\u{2212} Compaction");
  assert (contains joined "step one");
  (* toggle key flips both ways *)
  let key = Tui_message.compaction_key "msg_fold" in
  let lines =
    Tui_message.message_lines ~color:false ~compaction_fold:true
      ~verbosity:Tui_message.Medium ~expanded_groups:[ key ]
      ~width:80 message
  in
  assert (contains (String.concat "\n" lines) "step two");
  let lines =
    Tui_message.message_lines ~color:false ~compaction_fold:true
      ~verbosity:Tui_message.High ~expanded_groups:[ key ]
      ~width:80 message
  in
  assert (List.length lines = 1);
  (* running / failed / empty never fold *)
  let running =
    Message.Compaction
      {
        base = Message.base ~id:"msg_run" ();
        reason = "auto";
        status = Message.Compaction_running { summary = "partial" };
      }
  in
  assert (not (Tui_message.compaction_can_fold running));
  assert (not (Tui_message.compaction_can_fold (compaction "m" "  ")));
  (* summary rows expose the fold disclosure for clicks *)
  let rows =
    Tui_message.group_summary_rows ~color:false ~compaction_fold:true
      ~verbosity:Tui_message.Medium ~width:80 [ message ]
  in
  assert (rows = [ (key, 0) ]);
  let rows =
    Tui_message.group_summary_rows ~color:false
      ~verbosity:Tui_message.Medium ~width:80 [ message ]
  in
  assert (rows = []);
  (* palette command gated on the fold experiment *)
  let palette_titles has =
    let dialog =
      Tui_dialog.command_palette ~color_enabled:false
        ~has_compaction_fold:has ~filter:"compaction summary" ()
    in
    List.map
      (fun i -> i.Tui_dialog.value)
      (Tui_dialog.visible_options dialog)
  in
  assert (List.mem "session.compaction.toggle" (palette_titles true));
  assert (not (List.mem "session.compaction.toggle" (palette_titles false)));
  print_endline "test_par207 ok"
