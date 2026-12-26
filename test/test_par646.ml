(* par646: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run: routes/home.tsx,
   feature-plugins/{home/footer,prompt/footer}.tsx,
   component/prompt/{index,autocomplete,metadata,draft-stash,
   local-attachment}.tsx/ts, prompt/{attachment,history,stash,
   display,parse,mention,directory-completion,
   reference-completion}.ts/tsx, routes/session/composer/
   {index,tabs,subagents-tab,shell-tab,scripts-tab,
   terminals-tab}.tsx/ts).

   No provable new 1:1 gap found in this lane (par642 had just
   rescanned the same surfaces): placeholder truncation,
   metadata candidate shedding, autocomplete empty-search vs
   searched caps, directory-select dismissal, tab directory
   expansion, slash insertion, and attachment labelling were
   rechecked item by item and matched.  This test pins edge
   semantics probed in this lane; zero library change.  The
   editor-context subsystem and the composer draft media strip
   remain the known gaps recorded earlier, not new findings. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par646: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

(* --- component/prompt/metadata.tsx promptMetadataLayout --- *)

let () =
  let session = Session.create_new ~title:"par646" () in
  let tui =
    Tui.create ~agent:"build" ~model:"m" ~provider:"p"
      ~model_label:"Model" ~provider_label:"Provider" ~variant:"high"
      ~auto:true ~limit_label:("10 left", false) session
  in
  let visible width =
    Tui.metadata_visible ~width ~terminal_width:80 tui
  in
  let full = "Build auto \u{00b7} Model Provider \u{00b7} high  10 left" in
  let w = Tui.text_width full in
  check "metadata full row" (visible w = full);
  (* candidates shed auto first, keeping provider/variant/limit *)
  check "metadata sheds auto first"
    (visible (w - 1)
     = "Build \u{00b7} Model Provider \u{00b7} high  10 left");
  (* then the provider; variant and limit are never shed *)
  let no_auto = "Build \u{00b7} Model Provider \u{00b7} high  10 left" in
  check "metadata sheds provider second"
    (visible (Tui.text_width no_auto - 1)
     = "Build \u{00b7} Model \u{00b7} high  10 left");
  (* no candidate fits: the model truncates, agent/variant/limit stay *)
  let long =
    Tui.create ~agent:"build" ~model:"m" ~provider:"p"
      ~model_label:"ABCDEFGHIJKLMNOP" ~provider_label:"Provider"
      ~variant:"high" ~auto:true ~limit_label:("10 left", true) session
  in
  check "metadata truncates model to min 9"
    (Tui.metadata_visible ~width:20 ~terminal_width:80 long
     = "Build \u{00b7} ABCDEFGH\u{2026} \u{00b7} high  10 left");
  (* a space before the ellipsis collapses (/\s+…$/ -> …) *)
  let spaced =
    { long with Tui.model_label = "ABCDEFGH IJKLMNOP" }
  in
  check "metadata space-ellipsis collapses"
    (contains
       (Tui.metadata_visible ~width:20 ~terminal_width:80 spaced)
       "ABCDEFGH\u{2026}");
  (* shell mode is just "Shell"; no agent blanks the whole row *)
  check "metadata shell row"
    (Tui.metadata_visible ~width:80 ~terminal_width:80
       { tui with Tui.mode = Tui.Shell }
     = "Shell");
  check "metadata no agent blanks row"
    (Tui.metadata_visible ~width:80 ~terminal_width:80
       { tui with Tui.agent = "" }
     = "")

(* --- component/prompt/index.tsx placeholderText --- *)

let () =
  let session = Session.create_new ~title:"par646" () in
  let tui = { (Tui.create session) with Tui.placeholder_index = 0 } in
  check "placeholder full at wide terminal"
    (Tui.placeholder_visible ~terminal_width:200 tui
     = "Ask anything\u{2026} \"Fix a TODO in the codebase\"");
  (* width < 44: terminal - 5; at 44: min(75, 44 - 4) - 5 = 35 *)
  let at43 = Tui.placeholder_visible ~terminal_width:43 tui in
  let at44 = Tui.placeholder_visible ~terminal_width:44 tui in
  check "placeholder width under 44" (Tui.text_width at43 = 38);
  check "placeholder width at 44" (Tui.text_width at44 = 35);
  check "placeholder shell examples"
    (Tui.placeholder_visible ~terminal_width:200
       { tui with Tui.mode = Tui.Shell }
     = "Run a command\u{2026} \"ls -la\"");
  check "placeholder index wraps"
    (Tui.placeholder_visible ~terminal_width:200
       { tui with Tui.placeholder_index = 4 }
     = "Ask anything\u{2026} \"What is the tech stack of this project?\"")

(* --- component/prompt/autocomplete.tsx options caps --- *)

let option kind value =
  Tui_input.completion_option ~kind ~display:("@" ^ value) value

let command_option value =
  Tui_input.completion_option ~kind:Tui_input.OCommand
    ~display:("/" ^ value) value

let options_of state =
  match state.Tui_input.autocomplete with
  | Some ac -> ac.options
  | None -> []

let () =
  let commands =
    List.init 15 (fun i -> command_option (Printf.sprintf "cmd%02d" i))
  in
  let candidates = { Tui_input.no_candidates with commands } in
  (* empty search is not capped at 10 (only the fuzzysort branch
     slices); a searched prefix family is not either since
     2026-12-26 *)
  let state =
    Tui_input.refresh_autocomplete (Tui_input.of_text "/") candidates
  in
  check "command empty search uncapped"
    (List.length (options_of state) = 15);
  let state =
    Tui_input.refresh_autocomplete (Tui_input.of_text "/cmd") candidates
  in
  check "command searched prefix uncapped"
    (List.length (options_of state) = 15);
  (* reference: skills, references, agents, then files; empty
     search uncapped, searched capped at 10 *)
  let candidates =
    {
      Tui_input.no_candidates with
      skills = [ option Tui_input.OSkill "alpha" ];
      agents = [ option Tui_input.OAgent "agent" ];
      files =
        List.init 15 (fun i ->
            option Tui_input.OFile (Printf.sprintf "a%02d.ts" i));
    }
  in
  let state =
    Tui_input.refresh_autocomplete (Tui_input.of_text "@") candidates
  in
  let values = List.map (fun o -> o.Tui_input.value) (options_of state) in
  check "reference empty search uncapped and ordered"
    (List.length values = 17
    && List.hd values = "alpha"
    && List.nth values 1 = "agent");
  let state =
    Tui_input.refresh_autocomplete (Tui_input.of_text "@a") candidates
  in
  check "reference searched capped at 10"
    (List.length (options_of state) = 10)

(* --- autocomplete select / complete edges --- *)

let popup text mode index opt =
  {
    (Tui_input.of_text text) with
    autocomplete =
      Some
        {
          Tui_input.mode;
          index;
          query = "";
          options = [ opt ];
          selected = 0;
          failed = false;
          confirming = None;
        };
  }

let () =
  (* directory select: insertDirectory, then dismissedValue is
     the new text, so the popup stays closed until it changes *)
  let opt =
    Tui_input.completion_option ~kind:Tui_input.OFile ~is_directory:true
      ~display:"src/" "src/"
  in
  let state, _ =
    Tui_input.autocomplete_select (popup "/cd s" Tui_input.Directory 4 opt)
  in
  check "directory select inserts and dismisses"
    (state.text = "/cd src/" && state.autocomplete = None
    && state.dismissed = Some "/cd src/");
  let candidates =
    { Tui_input.no_candidates with directory_root = "/tmp" }
  in
  let state = Tui_input.refresh_autocomplete state candidates in
  check "directory dismissed stays closed" (state.autocomplete = None);
  let state =
    Tui_input.refresh_autocomplete
      { state with text = "/cd src/x"; cursor = 9 }
      candidates
  in
  check "directory reopen on text change"
    (match state.autocomplete with
     | Some ac -> ac.mode = Tui_input.Directory && ac.query = "src/x"
     | None -> false);
  (* tab on a reference directory: a trailing backslash becomes
     "/", and one leading "@" of the value is stripped *)
  let opt =
    Tui_input.completion_option ~kind:Tui_input.OFile ~is_directory:true
      ~display:"@foo\\" "@foo\\"
  in
  let state, _ =
    Tui_input.autocomplete_complete (popup "@f" Tui_input.Reference 0 opt)
  in
  check "reference tab expand backslash" (state.text = "@foo/");
  (* insertSlash deletes from the buffer start to the cursor,
     not just the slash token *)
  let opt =
    {
      (command_option "models") with
      Tui_input.queueable = true;
    }
  in
  let state, _ =
    Tui_input.autocomplete_select (popup "hello /mod" Tui_input.Command 6 opt)
  in
  check "queueable select replaces from start" (state.text = "/models ");
  (* a plain keymap command runs at once; hide(true) removes
     only the typed token, keeping text before it *)
  let opt =
    { (command_option "themes") with Tui_input.command_id = Some "theme.switch" }
  in
  let state, action =
    Tui_input.autocomplete_select (popup "hello /the" Tui_input.Command 6 opt)
  in
  check "command select keeps prefix and runs"
    (state.text = "hello " && action = Tui_input.Run_command "theme.switch")

(* --- prompt/attachment.ts promptAttachmentLabel --- *)

let chip ?name ?description label uri : Tui_input.file_chip =
  {
    uri;
    name;
    description;
    path = None;
    server = None;
    label;
    start = 0;
    stop = String.length label;
  }

let () =
  let image = "data:image/png;base64,AAA" in
  check "image label first"
    (Prompt_attach.label_for [] image = Some "[Image 1]");
  (* numbering is past the highest existing label of that kind,
     kinds number independently, removed numbers are not reused *)
  let files =
    [ chip "[Image 3]" image; chip "[PDF 7]" "data:application/pdf;base64,AAA" ]
  in
  check "image label past highest"
    (Prompt_attach.label_for files "data:image/png;base64,BBB"
     = Some "[Image 4]");
  check "pdf label independent"
    (Prompt_attach.label_for files "data:application/pdf;base64,BBB"
     = Some "[PDF 8]");
  (* an identical image (uri + name/description) reuses its
     label; different metadata takes a new number *)
  check "identical image reuses label"
    (Prompt_attach.label_for files image = Some "[Image 3]");
  check "image metadata differs new label"
    (Prompt_attach.label_for ~name:"other.png" files image
     = Some "[Image 4]");
  (* PDFs and videos never reuse, even identical *)
  check "identical pdf new label"
    (Prompt_attach.label_for files "data:application/pdf;base64,AAA"
     = Some "[PDF 8]");
  check "video file label"
    (Prompt_attach.label_for [] "file:///tmp/clip.MP4" = Some "[Video 1]");
  check "unsupported uri no label"
    (Prompt_attach.label_for [] "data:text/plain;base64,AAA" = None);
  check "pdf needs semicolon"
    (Prompt_attach.label_for [] "data:application/pdf" = None);
  print_endline "par646 ok"
