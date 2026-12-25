(* par526: composer/home rescan vs opencode v2.6.6 (original
   read as text only, never compiled or run: TS routes/home.tsx,
   component/prompt/{index,autocomplete,metadata,move,
   draft-stash,local-attachment}, prompt/{parse,display,content,
   part,mention,history,stash,attachment,codec,restore,traits,
   reference-completion,directory-completion,directory-recents,
   frecency}, feature-plugins/{home,prompt}/footer.tsx; cli-rs
   twins routes/home.rs, prompt/..., ui/prompt_input/...).

   Gap fixed, in serverFileURL's UNC branch
   (Prompt_attach.file_url_of_path, the uri a reference mention
   or pasted video submits): the host goes through the URL
   hostname setter, so localhost serializes as no host
   (\\localhost\share\a.ts is file:///share/a.ts), the host ends
   at ? or #, a colon outside an IPv6 literal or any forbidden
   domain code point (after %-decoding) leaves no host, a
   %-escaped ASCII host decodes, and an ends-in-a-number host
   reserializes as canonical IPv4 (127.1 is 127.0.0.1, an
   unparseable one leaves no host).  The port lowercased and
   percent-encoded whatever host spelling it was given.

   The rest pins edge semantics probed in this lane:
   mentionSearchBase's bare-# strip, withLineRange leaving
   directories bare, history move from a stale index, redo's
   removePrompt joiner, and clipboard expansion of only fully
   selected paste chips. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par526: " ^ name)

let url = Prompt_attach.file_url_of_path

let () =
  (* --- serverFileURL UNC host (reference-completion.ts) --- *)
  check "unc localhost drops"
    (url "\\\\localhost\\share\\a.ts" = "file:///share/a.ts"
     && url "//LOCALHOST/share/a.ts" = "file:///share/a.ts"
     && url "\\\\localhost" = "file:///");
  check "unc localhost dot stays"
    (url "\\\\localhost.\\share\\a.ts" = "file://localhost./share/a.ts");
  check "unc host ends at ? or #"
    (url "//srv?x/share/a.ts" = "file://srv/share/a.ts"
     && url "//srv#x/share/a.ts" = "file://srv/share/a.ts");
  check "unc colon host drops"
    (url "//srv:8080/share/a.ts" = "file:///share/a.ts");
  check "unc ipv6 host stands"
    (url "//[2001:DB8::1]/share/a.ts" = "file://[2001:db8::1]/share/a.ts"
     && url "//[::ffff:127.0.0.1]/share/a.ts"
        = "file://[::ffff:127.0.0.1]/share/a.ts");
  check "unc bad ipv6 host drops"
    (url "//[12345::]/share/a.ts" = "file:///share/a.ts"
     && url "//[abc]/share/a.ts" = "file:///share/a.ts"
     && url "//[::ffff:256.0.0.1]/share/a.ts" = "file:///share/a.ts");
  check "unc percent host decodes"
    (url "//%65xample.com/share/a.ts" = "file://example.com/share/a.ts"
     && url "//%6cocalhost/share/a.ts" = "file:///share/a.ts");
  check "unc forbidden host drops"
    (url "//my host/share/a.ts" = "file:///share/a.ts"
     && url "//a%20b/share/a.ts" = "file:///share/a.ts"
     && url "//a%zz/share/a.ts" = "file:///share/a.ts"
     && url "//a|b/share/a.ts" = "file:///share/a.ts");
  check "unc ipv4 host canonical"
    (url "//127.1/share/a.ts" = "file://127.0.0.1/share/a.ts"
     && url "//0x7f.1/share/a.ts" = "file://127.0.0.1/share/a.ts"
     && url "//2130706433/share/a.ts" = "file://127.0.0.1/share/a.ts");
  check "unc bad ipv4 host drops"
    (url "//256.0.0.1/share/a.ts" = "file:///share/a.ts"
     && url "//example.123/share/a.ts" = "file:///share/a.ts");
  check "unc plain host unchanged"
    (url "\\\\SRV\\Share\\a.ts" = "file://srv/Share/a.ts"
     && url "//srv/share/sub/../a.ts" = "file://srv/share/a.ts")

let () =
  (* --- reference-completion.ts mentionSearchBase --- *)
  let base = Tui_input.mention_search_base in
  check "search base bare hash" (base "a#" = "a" && base "#" = "#");
  check "search base range" (base "a#7" = "a" && base "a#7-" = "a");
  check "search base non-range" (base "a#x" = "a#x" && base "a##" = "a#");
  (* --- autocomplete.tsx withLineRange: directories stay bare --- *)
  let file =
    Tui_input.completion_option ~kind:Tui_input.OFile ~display:"a.ts" "a.ts"
  in
  let dir =
    Tui_input.completion_option ~is_directory:true ~kind:Tui_input.OFile
      ~display:"src/" "src/"
  in
  let values query =
    List.map
      (fun (o : Tui_input.completion_option) -> o.value)
      (Tui_input.with_line_range query [ file; dir ])
  in
  check "line range suffixes"
    (values "a#7" = [ "a.ts#7"; "src/" ]
     && values "a#7-" = [ "a.ts#7-"; "src/" ]
     && values "a#7-9" = [ "a.ts#7-9"; "src/" ]
     && values "a#9-7" = [ "a.ts#9-"; "src/" ]
     && values "a" = [ "a.ts"; "src/" ])

let entry text : Tui_input.history_entry =
  { text; mode = Normal; pasted = []; mentions = []; files = []; raw = None }

let () =
  (* --- prompt/history.tsx move: a stale index past a shrunk
     history reads entries.at(index) as undefined, so edited
     text refuses but an empty prompt steps back to the draft --- *)
  let draft = entry "draft" in
  let stale text =
    {
      (Tui_input.of_text text) with
      Tui_input.history = [];
      history_index = -1;
      draft = Some draft;
    }
  in
  check "history stale edited refuses"
    (Tui_input.history_move (stale "edited") 1 = None);
  (match Tui_input.history_move (stale "") 1 with
   | Some (restored, state) ->
       check "history stale empty restores draft"
         (restored.text = "draft" && state.history_index = 0
          && state.draft = None)
   | None -> check "history stale empty restores draft" false);
  (* --- prompt/history.tsx removePrompt joiner --- *)
  let removed text at =
    (Tui_input.remove_restored_at (Tui_input.of_text text) "undo" at).text
  in
  check "remove restored joins"
    (removed "a\n\nundo b" 3 = "a\n\n b"
     && removed "a undo\n\nb" 2 = "a \n\nb"
     && removed "a\n\nundo\n\nb" 3 = "a\n\nb"
     && removed "undo b" 0 = " b"
     && removed "a\n\nundo" 3 = "a");
  check "remove restored edited stays"
    (removed "a\n\nundx b" 3 = "a\n\nundx b"
     && (Tui_input.remove_restored_at (Tui_input.of_text "undo") "" 0).text
        = "undo");
  (* --- prompt/index.tsx getClipboardText: only a paste chip
     fully inside the selection expands --- *)
  let chip : Tui_input.pasted =
    { text = "BIG"; label = "[Pasted ~3 lines]"; start = 2; stop = 19 }
  in
  let state =
    {
      (Tui_input.of_text "x [Pasted ~3 lines] y") with
      Tui_input.pasted = [ chip ];
    }
  in
  let selected anchor cursor =
    Tui_input.selected_text_expanded
      { state with Tui_input.anchor = Some anchor; cursor }
  in
  check "clipboard expands full chip" (selected 0 21 = "x BIG y");
  check "clipboard partial chip verbatim"
    (selected 0 10 = "x [Pasted " && selected 5 21 = "sted ~3 lines] y");
  check "clipboard no selection" (selected 3 3 = "");
  print_endline "par526 ok"
