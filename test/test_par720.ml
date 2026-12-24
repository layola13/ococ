(* par720: composer draft media strip wiring vs opencode
   v2.6.6 (source read as text only, never compiled or run:
   cli-rs prompt/attach.rs Previews, prompt/editor.rs mount,
   component/media/strip.tsx MediaStrip/stripTiles).

   The strip was the known gap left by par714: draftMedia /
   draft images and prompt.images.view existed, but nothing
   painted the tiles above the textarea.  Now prompt_lines
   reserves clamp(terminal_height / 4, 4, 8) + 1 rows, the
   pixel overlay draws the tiles, and a tile click opens the
   viewer/preview at that index ("+N more" opens the first
   hidden item).  Legacy: first three data:image tiles at
   width height * 2 beside a width-8 "+N more", only when
   prompt.image_preview is explicitly on.  Rich: draftMedia
   tiles sized by stripTiles beside "+N more" at label
   width + 2, unless prompt.image_preview is explicitly
   off. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par720: " ^ name)

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i = i + n <= h && (String.sub haystack i n = needle || go (i + 1)) in
  n = 0 || go 0

let session = Session.create_new ~title:"par720" ()

let tui =
  Tui.create ~agent:"build" ~model:"m0" ~provider:"p0"
    ~directory:"/tmp/proj" ~color_enabled:false session

let chip label uri : Tui_input.file_chip =
  {
    uri;
    name = Some "pic.png";
    description = None;
    path = None;
    server = None;
    label;
    start = 0;
    stop = String.length label;
  }

let images n =
  List.init n (fun i ->
      chip
        (Printf.sprintf "[Image %d]" (i + 1))
        (Printf.sprintf "data:image/png;base64,AAAA%d" i))

let state ?(rich = false) ?stored files =
  let base =
    Tui_app.create ~width:100 ~height:30
      ~settings_stored:(fun setting ->
        match stored with
        | Some value when setting.Tui_dialogs.path = [ "prompt"; "image_preview" ] ->
            Some (Tui_dialogs.SBool value)
        | _ -> None)
      tui
  in
  {
    base with
    Tui_app.input = { base.Tui_app.input with Tui_input.files };
    screens =
      {
        base.Tui_app.screens with
        Tui_screens.experiments_flag_enabled =
          (fun name -> rich && name = "rich_media");
      };
  }

(* --- height: clamp(terminal_height / 4, 4, 8) --- *)
let () =
  check "height floor" (Tui_app.draft_strip_height ~terminal_height:12 = 4);
  check "height mid" (Tui_app.draft_strip_height ~terminal_height:30 = 7);
  check "height cap" (Tui_app.draft_strip_height ~terminal_height:60 = 8)

(* --- legacy gate: image_preview must be explicitly on --- *)
let () =
  check "legacy default off"
    (Tui_app.draft_strip (state (images 1)) ~width:80 ~terminal_height:30
     = None);
  check "legacy explicit off"
    (Tui_app.draft_strip
       (state ~stored:false (images 1))
       ~width:80 ~terminal_height:30
     = None);
  check "legacy explicit on"
    (Tui_app.draft_strip
       (state ~stored:true (images 1))
       ~width:80 ~terminal_height:30
     <> None);
  check "no files no strip"
    (Tui_app.draft_strip
       (state ~stored:true [])
       ~width:80 ~terminal_height:30
     = None)

(* --- legacy tiles: first three at height * 2, gap 1, then
       width-8 "+N more" opening index 3 --- *)
let () =
  match
    Tui_app.draft_strip
      (state ~stored:true (images 5))
      ~width:80 ~terminal_height:30
  with
  | None -> check "legacy strip exists" false
  | Some strip ->
      check "legacy strip height" (strip.Tui_app.strip_height = 7);
      let tiles = strip.Tui_app.strip_tiles in
      check "legacy tile count" (List.length tiles = 4);
      check "legacy tile widths"
        (List.map (fun t -> t.Tui_app.strip_width) tiles
         = [ 14; 14; 14; 8 ]);
      check "legacy tile xs"
        (List.map (fun t -> t.Tui_app.strip_x) tiles
         = [ 0; 15; 30; 45 ]);
      check "legacy more label/index"
        (match List.nth tiles 3 with
         | { Tui_app.strip_more = Some "+2 more"; strip_index = 3; _ } ->
             true
         | _ -> false);
      check "legacy rows"
        (Tui_app.draft_strip_rows
           (state ~stored:true (images 5))
           ~width:80 ~terminal_height:30
         = 8)

(* --- rich gate: on unless explicitly off; tiles sized by
       stripTiles (square image = height * 2) --- *)
let () =
  check "rich default on"
    (Tui_app.draft_strip
       (state ~rich:true (images 2))
       ~width:80 ~terminal_height:30
     <> None);
  check "rich explicit off"
    (Tui_app.draft_strip
       (state ~rich:true ~stored:false (images 2))
       ~width:80 ~terminal_height:30
     = None);
  match
    Tui_app.draft_strip
      (state ~rich:true (images 10))
      ~width:40 ~terminal_height:30
  with
  | None -> check "rich strip exists" false
  | Some strip ->
      let tiles = strip.Tui_app.strip_tiles in
      let more = List.nth tiles (List.length tiles - 1) in
      check "rich more present" (more.Tui_app.strip_more <> None);
      check "rich more opens first hidden"
        (more.Tui_app.strip_index = List.length tiles - 1);
      check "rich more width label+2"
        (match more.Tui_app.strip_more with
         | Some label ->
             more.Tui_app.strip_width = String.length label + 2
         | None -> false)

(* --- prompt_lines reserves the strip rows and paints the
       "+N more" label; without the gate the box is shorter --- *)
let () =
  let with_strip =
    Tui_app.prompt_lines ~width:80 ~height:30
      (state ~stored:true (images 5))
  in
  let without =
    Tui_app.prompt_lines ~width:80 ~height:30 (state (images 5))
  in
  check "prompt grows by strip rows"
    (List.length with_strip = List.length without + 8);
  check "more label painted"
    (contains (String.concat "\n" with_strip) "+2 more");
  check "no label without gate"
    (not (contains (String.concat "\n" without) "+2 more"))

(* --- click opens at index; "+N more" opens first hidden --- *)
let () =
  let st = state ~stored:true (images 5) in
  let opened, _ = Tui_app.open_prompt_images_at st 3 in
  check "open at index"
    (opened.Tui_app.image_index = 3
    && opened.Tui_app.panel <> None);
  let clamped, _ = Tui_app.open_prompt_images_at st 99 in
  check "open clamps" (clamped.Tui_app.image_index = 4);
  (* hit test agrees with the painted geometry *)
  match Tui_app.draft_strip_geometry st with
  | None -> check "strip geometry exists" false
  | Some (x0, y0, strip) ->
      let tile = List.nth strip.Tui_app.strip_tiles 1 in
      check "hit second tile"
        (Tui_app.draft_strip_hit st (x0 + tile.Tui_app.strip_x) y0
         = Some 1);
      let more = List.nth strip.Tui_app.strip_tiles 3 in
      check "hit more tile"
        (Tui_app.draft_strip_hit st (x0 + more.Tui_app.strip_x) y0
         = Some 3);
      check "miss below strip"
        (Tui_app.draft_strip_hit st x0
           (y0 + strip.Tui_app.strip_height)
         = None)

let () = print_endline "par720 ok"
