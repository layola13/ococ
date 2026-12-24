(* par710: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run: routes/home.tsx,
   component/prompt/{index,autocomplete,metadata}.tsx,
   component/prompt/{draft-stash,local-attachment}.ts,
   prompt/{history,stash,frecency,attachment,display,parse,
   content,traits}.ts(x), routes/session/composer/{index,tabs,
   subagents-tab,shell-tab,jobs-tab,terminals-tab}.tsx/ts,
   feature-plugins/{home,prompt}/footer.tsx; par702/par706
   checked first).

   No provable new 1:1 gap found in this pass: submit order
   (exit words and argument slash ahead of shell, queue
   refusals, blank home/session/shell arms, agent/model/
   unavailable gates with the shell-in-session exemption),
   clear retention, paste folding/attachment resolution,
   history/stash/frecency persistence, composer tabs and
   hints, logo/metadata/placeholder/home-footer geometry all
   match item by item. The editor-context subsystem and the
   tui.prompt.append server event remain the known gaps
   recorded earlier, not new findings. These probes pin edge
   semantics rechecked in this lane. Zero library change. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par710: " ^ name)

(* --- routes/home.tsx UpdateNotification + placeholderText --- *)

let session = Session.create_new ~title:"par710" ()

let () =
  let text kind remote =
    Tui_feature.update_notification_text
      { Tui_feature.kind; version = "2.7.0"; remote }
  in
  check "update available" (text `Available false = Some "/update to install v2.7.0");
  check "update installed" (text `Installed false = Some "/exit restart to use v2.7.0");
  check "update remote available"
    (text `Available true = Some "remote server update available");
  check "update remote installed hidden" (text `Installed true = None);
  (* placeholderText width: < 44 ? width - 5 :
     min(75, width - 4) - 5, takeWidth then trimEnd, so the
     visible placeholder never exceeds that budget and a wide
     terminal caps at 70 cells *)
  let tui =
    { (Tui.create ~color_enabled:false session) with
      Tui.placeholder_index = 1 }
  in
  let width terminal_width =
    Tui.text_width (Tui.placeholder_visible ~terminal_width tui)
  in
  check "placeholder width 43" (width 43 <= 38);
  check "placeholder width 44" (width 44 <= 35);
  check "placeholder width 79" (width 79 <= 70);
  check "placeholder width capped" (width 200 = width 79);
  check "placeholder tiny terminal" (width 6 <= 1);
  (* shell examples rotate by the same index modulo 3 *)
  let shell index =
    Tui.placeholder_text
      { tui with Tui.mode = Tui.Shell; placeholder_index = index }
  in
  check "shell placeholder 0" (shell 0 = "Run a command\u{2026} \"ls -la\"");
  check "shell placeholder wraps" (shell 3 = shell 0);
  check "shell placeholder 2" (shell 2 = "Run a command\u{2026} \"pwd\"");
  (* prompt/footer.tsx shell hint: "esc shell" under 44,
     "esc exit shell mode" from 44 *)
  check "shell hint narrow" (Tui.shell_footer_hints 43 = "esc shell");
  check "shell hint wide" (Tui.shell_footer_hints 44 = "esc exit shell mode")

(* --- prompt/display.ts triggers (autocomplete.tsx onInput) --- *)

let () =
  let mention text = Tui_input.mention_trigger text (String.length text) in
  let slash text = Tui_input.slash_trigger text (String.length text) in
  check "mention at start" (mention "@build" = Some 0);
  check "mention after space" (mention "hi @build" = Some 3);
  (* only the last @ is judged: an earlier valid trigger does
     not reopen when the last one is glued to text *)
  check "mention last only" (mention "@a x@y" = None);
  check "mention query whitespace" (mention "@a b" = None);
  (* JS \s before the trigger: NBSP counts, U+0085 does not *)
  check "mention nbsp before" (mention "\u{00a0}@a" = Some 2);
  check "mention nel before" (mention "\u{0085}@a" = None);
  check "slash at start" (slash "/model" = Some 0);
  (* slashTriggerIndex loops to an earlier slash whose before
     is whitespace, but a query holding whitespace or another
     slash refuses outright *)
  check "slash glued earlier" (slash "a/b /model" = Some 4);
  check "slash query whitespace" (slash "/model x" = None);
  check "slash inner slash" (slash "/a/b" = None);
  check "slash nbsp before" (slash "\u{00a0}/model" = Some 2)

(* --- autocomplete.tsx emptyMessage --- *)

let () =
  check "empty command"
    (Tui_input.autocomplete_empty_message Tui_input.Command
    = "No matching commands");
  check "empty reference"
    (Tui_input.autocomplete_empty_message Tui_input.Reference
    = "No matching files, agents, or references");
  check "empty reference failed"
    (Tui_input.autocomplete_empty_message ~failed:true Tui_input.Reference
    = "Could not search files. Keep typing to try again.");
  check "empty directory"
    (Tui_input.autocomplete_empty_message Tui_input.Directory
    = "No matching directories");
  check "empty directory failed"
    (Tui_input.autocomplete_empty_message ~failed:true Tui_input.Directory
    = "Could not search directories. Keep typing to try again.");
  (* a failed command search still reads as no matches *)
  check "empty command failed"
    (Tui_input.autocomplete_empty_message ~failed:true Tui_input.Command
    = "No matching commands")

(* --- prompt/attachment.ts promptAttachmentLabel --- *)

let chip ?name ?description ~uri label : Tui_input.file_chip =
  { uri; name; description; path = None; server = None; label; start = 0; stop = 0 }

let () =
  let label = Prompt_attach.label_for in
  check "label image first" (label [] "data:image/png;base64,AA" = Some "[Image 1]");
  check "label pdf" (label [] "data:application/pdf;base64,AA" = Some "[PDF 1]");
  (* attachmentKind needs the ; after pdf, and only
     mp4/mov/m4v file uris count as video *)
  check "label pdf no semicolon" (label [] "data:application/pdf" = None);
  check "label video data" (label [] "data:video/mp4;base64,AA" = Some "[Video 1]");
  check "label video file" (label [] "file:///tmp/clip.MOV" = Some "[Video 1]");
  check "label webm file unsupported" (label [] "file:///tmp/clip.webm" = None);
  check "label text unsupported" (label [] "data:text/plain;base64,AA" = None);
  (* numbering is past the highest existing label of the kind,
     gaps included; other kinds do not count *)
  let files =
    [ chip ~uri:"data:image/png;base64,AA" "[Image 3]";
      chip ~uri:"data:application/pdf;base64,AA" "[PDF 9]" ]
  in
  check "label past highest"
    (label files "data:image/png;base64,BB" = Some "[Image 4]");
  (* an identical image (uri + name/description metadata)
     reuses its label; a different name takes a new number,
     and PDF/Video never reuse *)
  let files = [ chip ~name:"a.png" ~uri:"data:image/png;base64,AA" "[Image 2]" ] in
  check "label image reuse"
    (label ~name:"a.png" files "data:image/png;base64,AA" = Some "[Image 2]");
  check "label image other name"
    (label ~name:"b.png" files "data:image/png;base64,AA" = Some "[Image 3]");
  let files = [ chip ~name:"a.pdf" ~uri:"data:application/pdf;base64,AA" "[PDF 2]" ] in
  check "label pdf no reuse"
    (label ~name:"a.pdf" files "data:application/pdf;base64,AA" = Some "[PDF 3]")

(* --- prompt/frecency.tsx parseFrecency + calculateFrecency --- *)

let () =
  let entries =
    Prompt_attach.parse_frecency
      "{\"path\":\"/a\",\"frequency\":1,\"lastOpen\":100}\n\
       {\"path\":\"/b\",\"frequency\":2,\"lastOpen\":300}\n\
       {\"path\":\"/a\",\"frequency\":5,\"lastOpen\":200}\n\
       not json\n"
  in
  check "frecency dedup count" (List.length entries = 2);
  (* latest line per path wins, sorted by lastOpen descending *)
  check "frecency order"
    (List.map (fun e -> e.Prompt_attach.frecency_path) entries = [ "/b"; "/a" ]);
  check "frecency latest frequency"
    ((List.nth entries 1).Prompt_attach.frequency = 5.);
  (* a null line throws in the original reduce: whole load empty *)
  check "frecency null line" (Prompt_attach.parse_frecency "null\n" = []);
  (* __proto__ never becomes an own property *)
  check "frecency proto omitted"
    (Prompt_attach.parse_frecency
       "{\"path\":\"__proto__\",\"frequency\":1,\"lastOpen\":1}\n"
    = []);
  (* score decays by age in days: freq / (1 + ageDays) *)
  let score now = Prompt_attach.frecency_score entries ~now_ms:now "/a" in
  check "frecency score now" (score 200. = 5.);
  check "frecency score one day" (score (200. +. 86400000.) = 2.5);
  check "frecency score missing"
    (Prompt_attach.frecency_score entries ~now_ms:200. "/nope" = 0.)

(* --- prompt/stash.tsx parsePromptStash --- *)

let () =
  let entries =
    Tui_data.parse_stash
      "{\"prompt\":{\"text\":\"keep\",\"pasted\":[]},\"timestamp\":10}\n\
       {\"prompt\":{\"text\":\"no ts\",\"pasted\":[]}}\n\
       {\"prompt\":{\"text\":\"bad ts\",\"pasted\":[]},\"timestamp\":\"10\"}\n\
       {\"prompt\":{\"text\":\"bad pasted\",\"pasted\":{}},\"timestamp\":11}\n\
       {\"prompt\":{\"pasted\":[]},\"timestamp\":12}\n\
       garbage\n"
  in
  check "stash invalid dropped"
    (List.map (fun e -> e.Tui_screens.text) entries = [ "keep" ]);
  (* last 50 kept, oldest dropped *)
  let many =
    List.init 55 (fun i ->
        Printf.sprintf
          "{\"prompt\":{\"text\":\"s%d\",\"pasted\":[]},\"timestamp\":%d}" i i)
    |> String.concat "\n"
  in
  let entries = Tui_data.parse_stash many in
  check "stash cap 50" (List.length entries = 50);
  check "stash cap drops oldest"
    ((List.hd entries).Tui_screens.text = "s5"
    && (List.nth entries 49).Tui_screens.text = "s54");
  (* parsePromptInfo: a server file without a recorded origin
     gains server:"" on read *)
  let entries =
    Tui_data.parse_stash
      "{\"prompt\":{\"text\":\"x\",\"pasted\":[],\"files\":[{\"uri\":\"file:///srv/a.png\"}]},\"timestamp\":1}\n"
  in
  (match entries with
   | [ entry ] ->
       check "stash server origin filled"
         (match Json.find "files" entry.Tui_screens.prompt with
          | Some (Json.Array [ file ]) ->
              Json.find "server" file = Some (Json.String "")
          | _ -> false)
   | _ -> check "stash server origin filled" false)

(* --- prompt/history.tsx parsePromptHistory --- *)

let () =
  let entries =
    Prompt_attach.parse_history
      "{\"text\":\"one\",\"pasted\":[]}\n\
       {\"text\":\"bad pasted\",\"pasted\":{}}\n\
       {\"pasted\":[]}\n\
       {\"text\":\"two\",\"pasted\":[],\"mode\":\"shell\"}\n"
  in
  check "history invalid dropped"
    (List.map (fun (e : Tui_input.history_entry) -> e.text) entries = [ "one"; "two" ]);
  check "history shell mode kept"
    ((List.nth entries 1).mode = Tui_input.Shell);
  let many =
    List.init 55 (fun i ->
        Printf.sprintf "{\"text\":\"h%d\",\"pasted\":[]}" i)
    |> String.concat "\n"
  in
  let entries = Prompt_attach.parse_history many in
  check "history cap 50" (List.length entries = 50);
  check "history cap drops oldest"
    ((List.hd entries).text = "h5")
