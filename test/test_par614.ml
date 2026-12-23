(* par614: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run: routes/home.tsx,
   feature-plugins/{home/footer,prompt/{footer,goal,btw}}.tsx,
   component/prompt/{index,autocomplete,metadata,move,
   draft-stash,local-attachment}.tsx/ts, component/dialog-stash.tsx,
   prompt/{attachment,codec,content,directory-completion,
   directory-recents,display,frecency,history,mention,parse,part,
   reference-completion,restore,stash,traits}.ts/tsx,
   routes/session/composer/{index,tabs,subagents-tab,shell-tab,
   scripts-tab,terminals-tab}.tsx/ts).

   Gap fixed: autocomplete insertPart dedups file parts by URI
   alone (component/prompt/autocomplete.tsx: files.findIndex by
   uri; the kept part's mention text/range are rewritten to the
   newly inserted one, a mentionless kept part stays the only
   part). The replica matched a restored chip only by name (and
   reference root), so a history/stash part whose name differs
   from its mention text -- which par602 deliberately keeps as a
   chip -- duplicated on re-selecting the same file: the submit
   payload carried the same URI twice, once as the chip and once
   as the new mention. A chip (or mention) whose file: URI names
   the option's path with the same line-range query now dedups
   whatever name it was restored under; a different range query
   is a different URI and still adds its own part. The
   editor-context subsystem and the composer draft media strip
   remain the known gaps recorded earlier, not new findings. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par614: " ^ name)

let opt ?description ?(is_directory = false) ?server_path ~kind ~display
    value =
  Tui_input.completion_option ?description ~is_directory ?server_path
    ~kind ~display value

let chip ?name ?(label = "") ~uri () : Tui_input.file_chip =
  {
    uri;
    name;
    description = None;
    path = None;
    server = None;
    label;
    start = 0;
    stop = String.length label;
  }

let select state index option =
  let ac : Tui_input.autocomplete =
    {
      mode = Tui_input.Reference;
      index;
      query = "";
      options = [ option ];
      selected = 0;
      failed = false;
      confirming = None;
    }
  in
  fst (Tui_input.autocomplete_select { state with autocomplete = Some ac })

(* --- insertPart URI dedup: restored name differs from mention --- *)

let () =
  let docs =
    opt ~kind:Tui_input.OReference ~is_directory:true
      ~server_path:"/refs/docs" ~display:"@docs" "docs"
  in
  (* mentioned chip restored under another name and mention text:
     re-selecting @docs rewrites its mention, adds no second part *)
  let state =
    {
      (Tui_input.of_text "@old y @do") with
      files =
        [
          chip ~name:"other-name" ~label:"@old"
            ~uri:"file:///refs/docs" ();
        ];
    }
  in
  let after = select state 7 docs in
  check "uri dedup mentioned chip adds no mention" (after.mentions = []);
  check "uri dedup mentioned chip rewrites label and range"
    (match after.files with
     | [ file ] ->
         file.label = "@docs" && file.start = 7 && file.stop = 12
         && file.name = Some "other-name"
     | _ -> false);
  check "uri dedup mentioned chip text" (after.text = "@old y @docs ");
  (* mentionless chip restored under another name stays the only
     part and stays mentionless *)
  let state =
    {
      (Tui_input.of_text "@do") with
      files =
        [ chip ~name:"other-name" ~uri:"file:///refs/docs" () ];
    }
  in
  let after = select state 0 docs in
  check "uri dedup mentionless chip adds no mention"
    (after.mentions = [] && after.text = "@docs ");
  check "uri dedup mentionless chip stays mentionless"
    (match after.files with
     | [ file ] -> file.label = "" && file.name = Some "other-name"
     | _ -> false);
  (* same label and name shape, different URI: its own part *)
  let state =
    {
      (Tui_input.of_text "@old y @do") with
      files =
        [
          chip ~name:"other-name" ~label:"@old"
            ~uri:"file:///other/docs" ();
        ];
    }
  in
  let after = select state 7 docs in
  check "different uri is its own part"
    (List.length after.mentions = 1 && List.length after.files = 1)

(* --- insertPart URI dedup: local file and percent-encoding --- *)

let () =
  let file =
    opt ~kind:Tui_input.OFile ~display:"lib/a.ml" "lib/a.ml"
  in
  let uri = "file://" ^ Sys.getcwd () ^ "/lib/a.ml" in
  let state =
    {
      (Tui_input.of_text "@lib/a") with
      files = [ chip ~name:"renamed.ml" ~uri () ];
    }
  in
  let after = select state 0 file in
  check "local uri dedup mentionless chip"
    (after.mentions = [] && List.length after.files = 1
    && after.text = "@lib/a.ml ");
  let spaced =
    opt ~kind:Tui_input.OReference ~server_path:"/refs/my docs"
      ~display:"@docs" "docs"
  in
  let state =
    {
      (Tui_input.of_text "@do") with
      files =
        [ chip ~name:"x" ~uri:"file:///refs/my%20docs" () ];
    }
  in
  let after = select state 0 spaced in
  check "percent-encoded uri dedups"
    (after.mentions = [] && List.length after.files = 1)

(* --- insertPart URI dedup: the line-range query is part of it --- *)

let () =
  let ranged =
    opt ~kind:Tui_input.OReference ~server_path:"/refs/docs/a.ml"
      ~display:"docs/a.ml#1" "docs/a.ml#1"
  in
  let state =
    {
      (Tui_input.of_text "@docs/a.ml#1 @docs/a") with
      files =
        [
          chip ~name:"other" ~label:"@docs/a.ml#1"
            ~uri:"file:///refs/docs/a.ml?start=1&end=1" ();
        ];
    }
  in
  let after = select state 14 ranged in
  check "same range query dedups"
    (after.mentions = [] && List.length after.files = 1);
  let state =
    {
      (Tui_input.of_text "@docs/a.ml#2 @docs/a") with
      files =
        [
          chip ~name:"other" ~label:"@docs/a.ml#2"
            ~uri:"file:///refs/docs/a.ml?start=2&end=2" ();
        ];
    }
  in
  let after = select state 14 ranged in
  check "different range query is its own part"
    (List.length after.mentions = 1 && List.length after.files = 1);
  let plain =
    opt ~kind:Tui_input.OReference ~server_path:"/refs/docs/a.ml"
      ~display:"docs/a.ml" "docs/a.ml"
  in
  let after = select state 14 plain in
  check "ranged uri does not dedup the plain file"
    (List.length after.mentions = 1 && List.length after.files = 1)

(* --- insertPart URI dedup: a mention under another display name --- *)

let () =
  let file =
    opt ~kind:Tui_input.OReference ~server_path:"/refs/docs/a.ml"
      ~display:"docs/a.ml" "docs/a.ml"
  in
  let mention : Tui_input.mention =
    {
      kind = Tui_input.Reference;
      name = "old/a.ml";
      start = 0;
      stop = 9;
      text = "@old/a.ml";
      path = Some "/refs/docs/a.ml";
    }
  in
  let state =
    { (Tui_input.of_text "@old/a.ml @do") with mentions = [ mention ] }
  in
  let after = select state 10 file in
  check "mention under another name moves instead of duplicating"
    (match after.mentions with
     | [ moved ] ->
         moved.name = "docs/a.ml" && moved.start = 10
         && after.text = "@old/a.ml @docs/a.ml "
     | _ -> false)
