(* Feature-plugin TUI surfaces, 1:1 semantic port of:
   - feature-plugins/system/diff-viewer.tsx +
     diff-viewer-file-tree-utils.ts (file tree, hunk/file jumps,
     reviewed set, single-patch, source labels)
   - feature-plugins/system/plugins.tsx (entry inventory, footer,
     internal visibility, toggle/update/check affordances)
   - feature-plugins/system/stats.tsx + stats-data.ts (poster:
     big-digit tokens, activity calendar, metrics)
   - routes/home.tsx UpdateNotification slot
   - routes/session/dialog-message.tsx copy text +
     prompt/restore.ts restored prompt + draft-stash append
   - component/terminal-pane.tsx embedded terminal screen
     (cell grid fed by pty output; key presses encoded back)
   Pure data/logic; tui_app owns state/keys/render, tui_wiring
   owns effects (fork/revert/clipboard/plugin/pty). *)

(* ---------- dialog-message copy / prompt restore ---------- *)

(* dialog-message.tsx Copy: user text, assistant text parts joined
   by newline, other messages their text field, else "". *)
let message_copy_text (message : Message.t) =
  match message with
  | Message.User m -> m.text
  | Message.Assistant m ->
      m.content
      |> List.filter_map (function
           | Message.Text { text; _ } -> Some text
           | _ -> None)
      |> String.concat "\n"
  | Message.System m -> m.text
  | Message.Synthetic m -> m.text
  | Message.Skill m -> m.text
  | _ -> ""

(* prompt/restore.ts: a sent user prompt read back for the
   composer. Text is restored verbatim; file/agent mentions ride
   along in the message record (media bytes are re-read by the
   caller when present). *)
let restored_prompt_text (message : Message.t) =
  match message with Message.User m -> Some m.text | _ -> None

(* prompt/history.tsx appendPrompt: restored text is appended
   after anything already typed, separated by a blank line;
   empty draft takes the restored text as-is, and an empty
   restored text still leaves the separator behind a draft
   (text = prompt.text ? prompt.text + "\n\n" : ""). *)
let append_prompt draft restored =
  if draft = "" then restored else draft ^ "\n\n" ^ restored

(* ---------- diff viewer (diff-viewer.tsx) ---------- *)

type diff_file = {
  file : string;
  patch : string;
  additions : int;
  deletions : int;
  status : string; (* added | deleted | modified *)
}

let diff_sources =
  [
    ("branch", "All", "Branch + local changes");
    ("committed", "Committed", "Branch commits only");
    ("working", "Uncommitted", "Local changes only");
    ("turn", "Last turn", "Latest session turn");
  ]

let diff_source_label mode =
  match List.find_opt (fun (id, _, _) -> id = mode) diff_sources with
  | Some (_, label, _) -> label
  | None -> mode

(* diff-viewer.tsx DiffViewer: the initial mode is the route's
   explicit mode, else the remembered memory.source, else the
   config diffs.source, else "branch"; a pick outside the
   offered sources (turn without a session, or an unknown
   value) falls back to "branch" rather than to the next
   preference. *)
let diff_initial_source ?explicit ?memory ?config ~has_session () =
  let initial =
    match explicit with
    | Some _ as value -> value
    | None -> (
        match memory with Some _ as value -> value | None -> config)
  in
  let sources =
    if has_session then [ "branch"; "committed"; "working"; "turn" ]
    else [ "branch"; "committed"; "working" ]
  in
  match initial with
  | Some mode when List.mem mode sources -> mode
  | _ -> "branch"

let starts_with s prefix =
  let n = String.length prefix in
  String.length s >= n && String.sub s 0 n = prefix

let strip_prefix s prefix =
  if starts_with s prefix then
    String.sub s (String.length prefix) (String.length s - String.length prefix)
  else s

(* Parse a unified diff (git diff output, possibly multi-file)
   into DiffFile records. The original file list comes from
   name-status (vcs/git.ts, --no-renames), so binary and
   mode-only changes are listed too with an empty-ish patch;
   here the file falls back to the diff --git / rename / Binary
   header when no ---/+++ pair exists. Counts follow the hunk
   bodies: an added line whose content starts with "++ " is
   "+++ ..." in the patch and still counts (the remaining hunk
   counts tell it from the +++ header). A bare patch without
   diff --git headers becomes one file named by its +++ line. *)
let parse_patch text =
  let lines = String.split_on_char '\n' text in
  let files = ref [] in
  let current = ref None in
  let old_left = ref 0 and new_left = ref 0 in
  let flush () =
    match !current with
    | None -> ()
    | Some (file, patch_lines, additions, deletions, status) ->
        if file <> "" then
          files :=
            {
              file;
              patch = String.concat "\n" (List.rev patch_lines);
              additions;
              deletions;
              status;
            }
            :: !files;
        current := None;
        old_left := 0;
        new_left := 0
  in
  let ensure () =
    match !current with
    | Some _ -> ()
    | None -> current := Some ("", [], 0, 0, "modified")
  in
  let update f =
    ensure ();
    match !current with Some c -> current := Some (f c) | None -> ()
  in
  (* vcs/patch.ts parseQuotedPath: git quotes a header path
     carrying a tab/quote/backslash/control character even with
     core.quotepath=false; the t/n/r/quote/backslash escapes
     decode, any other escaped character stands for itself.
     Returns the decoded path and the index just past the
     closing quote. *)
  let parse_quoted_path value =
    let len = String.length value in
    if len = 0 || value.[0] <> '"' then None
    else
      let buf = Buffer.create len in
      let rec go i =
        if i >= len then None
        else if value.[i] = '"' then Some (Buffer.contents buf, i + 1)
        else if value.[i] = '\\' then
          if i + 1 >= len then None
          else begin
            Buffer.add_char buf
              (match value.[i + 1] with
               | 't' -> '\t'
               | 'n' -> '\n'
               | 'r' -> '\r'
               | other -> other);
            go (i + 2)
          end
        else begin
          Buffer.add_char buf value.[i];
          go (i + 1)
        end
      in
      go 1
  in
  (* vcs/patch.ts parsePathToken: a quoted token decodes, an
     unquoted one ends at the tab before a timestamp. *)
  let parse_path_token value =
    if starts_with value "\"" then
      match parse_quoted_path value with
      | Some (path, _) -> path
      | None -> value
    else
      match String.index_opt value '\t' with
      | Some i -> String.sub value 0 i
      | None -> value
  in
  let strip_ab path =
    if starts_with path "a/" || starts_with path "b/" then
      String.sub path 2 (String.length path - 2)
    else path
  in
  (* "a/<path> b/<path>" (diff --git), "a/<path> and b/<path>
     differ" (Binary files): the b/ side names the file, as in
     vcs/patch.ts fileFromGitHeader (first " b/" separator, or
     the second quoted token). Only the Binary form carries the
     " differ" suffix: a diff --git path may itself end in
     " differ". *)
  let file_of_git_header ~binary rest =
    let strip_differ path =
      let suffix = " differ" in
      if
        binary && String.length path > String.length suffix
        && String.sub path
             (String.length path - String.length suffix)
             (String.length suffix)
           = suffix
      then String.sub path 0 (String.length path - String.length suffix)
      else path
    in
    if starts_with rest "\"" then
      match parse_quoted_path rest with
      | None -> ""
      | Some (_, after) ->
          let second =
            String.sub rest after (String.length rest - after)
            |> String.trim
          in
          let second =
            if binary && starts_with second "and " then
              String.sub second 4 (String.length second - 4)
            else second
          in
          if second = "" then ""
          else strip_differ (strip_ab (parse_path_token second))
    else
      let rec find i =
        if i + 3 > String.length rest then None
        else if String.sub rest i 3 = " b/" then
          Some (String.sub rest (i + 3) (String.length rest - i - 3))
        else find (i + 1)
      in
      match find 0 with
      | Some path -> strip_differ (parse_path_token path)
      | None -> ""
  in
  let path_of_header line =
    (* --- a/<path>[\t<timestamp>] / +++ b/<path>, either side
       possibly a quoted token *)
    strip_ab (parse_path_token (String.sub line 4 (String.length line - 4)))
  in
  List.iter
    (fun line ->
      if starts_with line "diff --git " then begin
        flush ();
        let rest = String.sub line 11 (String.length line - 11) in
        current :=
          Some (file_of_git_header ~binary:false rest, [ line ], 0, 0, "modified")
      end
      else begin
        ensure ();
        let in_hunk = !old_left > 0 || !new_left > 0 in
        (match Tui_util.parse_hunk_header line with
         | Some (_, old_count, _, new_count) ->
             old_left := old_count;
             new_left := new_count
         | None ->
             if in_hunk then begin
               if starts_with line "+" then decr new_left
               else if starts_with line "-" then decr old_left
               else if starts_with line "\\" then ()
               else begin
                 decr old_left;
                 decr new_left
               end
             end);
        update (fun (file, patch, add, del, status) ->
            let file, status =
              if in_hunk then (file, status)
              else if starts_with line "new file mode" then (file, "added")
              else if starts_with line "deleted file mode" then
                (file, "deleted")
              else if starts_with line "rename to " then
                ( parse_path_token
                    (String.sub line 10 (String.length line - 10)),
                  status )
              else if starts_with line "copy to " then
                ( parse_path_token
                    (String.sub line 8 (String.length line - 8)),
                  status )
              else if starts_with line "Binary files " then
                let name =
                  file_of_git_header ~binary:true
                    (String.sub line 13 (String.length line - 13))
                in
                if name <> "" then (name, status) else (file, status)
              else if starts_with line "+++ " then
                let path = path_of_header line in
                if path = "/dev/null" then (file, "deleted")
                else (path, status)
              else if starts_with line "--- " then
                let path = path_of_header line in
                if path = "/dev/null" then (file, "added")
                else if file = "" then (path, status)
                else (file, status)
              else (file, status)
            in
            let add, del =
              if in_hunk && starts_with line "+" then (add + 1, del)
              else if in_hunk && starts_with line "-" then (add, del + 1)
              else (add, del)
            in
            (file, line :: patch, add, del, status))
      end)
    lines;
  flush ();
  List.rev !files

(* Hunk header line indexes inside a patch (@@ -a,b +c,d @@). *)
let hunk_starts patch =
  String.split_on_char '\n' patch
  |> List.mapi (fun i line -> (i, line))
  |> List.filter_map (fun (i, line) ->
         if Tui_util.parse_hunk_header line <> None then Some i else None)

(* diff-viewer-image.tsx isDiffImageFile *)
let is_diff_image_file file =
  (* /\.(png|jpe?g|webp|gif)$/i: without the m flag the JS $
     matches only at the very end of input, so a filename ending
     in a line terminator ("a.png\n", legal on Unix) is NOT an
     image file; cli-rs viewer.rs ends_with agrees *)
  let lower = String.lowercase_ascii file in
  List.exists
    (fun suffix ->
      String.length lower >= String.length suffix
      && String.sub lower
           (String.length lower - String.length suffix)
           (String.length suffix)
         = suffix)
    [ ".png"; ".jpg"; ".jpeg"; ".webp"; ".gif" ]

(* viewer.rs Preview: a working-tree image card's bytes state.
   Ready carries the decoded pixel size (the bytes stay on disk;
   the enlarge dialog re-reads the path). *)
type diff_preview =
  | Diff_preview_loading
  | Diff_preview_failed
  | Diff_preview_undecodable
  | Diff_preview_ready of int * int

(* viewer.rs previewed: the card shows the working-tree image
   unless the source is committed or the file is deleted. *)
let diff_previewed ~mode (file : diff_file) =
  mode <> "committed" && is_diff_image_file file.file
  && file.status <> "deleted"

(* view.rs image_height: a quarter of the terminal, 3..8 rows *)
let diff_image_height ~terminal_height =
  max 3 (min 8 (terminal_height / 4))

(* view.rs image_body rows (text form): the label, then the
   slot column of height+2 rows with gap 1 under the label --
   a ready preview fills it with the picture, a gap and the
   size / enlarge row, while a loading/failed/undecodable
   line sits at its top and the rest of the slot stays blank,
   so the card does not shrink until the preview lands *)
let diff_image_body_lines ~terminal_height preview =
  let height = diff_image_height ~terminal_height in
  let slot =
    match preview with
    | Some (Diff_preview_ready (width, tall)) ->
        List.init height (fun _ -> "")
        @ [ ""; Printf.sprintf "%d x %d  Click to enlarge" width tall ]
    | None | Some Diff_preview_loading ->
        "Loading image…" :: List.init (height + 1) (fun _ -> "")
    | Some Diff_preview_failed ->
        "Could not load image" :: List.init (height + 1) (fun _ -> "")
    | Some Diff_preview_undecodable ->
        "Could not decode image" :: List.init (height + 1) (fun _ -> "")
  in
  "Working tree preview" :: "" :: slot @ [ "" ]

(* diff-viewer-file-menu.tsx: width min(19, terminal width) *)
let diff_menu_width ~terminal_width = min 19 terminal_width

(* file_menu.rs: the one row's label *)
let diff_menu_label ~reviewed =
  if reviewed then "Mark incomplete" else "Mark complete"

(* view.rs body fallback: a previewed image gets the image
   body; a committed/deleted image its explanatory line (even
   when a patch exists); a patch-less file the no-patch line. *)
let diff_file_fallback ~mode (file : diff_file) =
  if diff_previewed ~mode file then None
  else if mode = "committed" && is_diff_image_file file.file then
    Some
      "Committed image preview unavailable. The working-tree image \
       is not shown."
  else if file.status = "deleted" && is_diff_image_file file.file then
    Some
      "Deleted image. The previous revision is not available for \
       preview."
  else if file.patch = "" then
    (* diff-viewer.tsx Match on the truthy patch / view.rs
       !patch.is_empty(): a whitespace-only patch still renders
       as a diff, it is not the no-patch fallback *)
    Some "No patch available for this file."
  else None

(* --- file tree (diff-viewer-file-tree-utils.ts) --- *)

type tree_node = {
  id : int;
  name : string;
  parent : int option;
  mutable children : int list;
  depth : int;
  kind : [ `Directory | `File ];
  file_index : int option;
}

type file_tree = { roots : int list; nodes : tree_node array }

type tree_row = {
  row_id : int;
  row_depth : int;
  row_kind : [ `Directory | `File ];
  row_name : string;
  row_file_index : int option;
}

let build_file_tree (files : diff_file list) : file_tree =
  (* Linear build: appending to nodes/roots/children lists per
     node was O(n^2) -- a 13k-file diff (one directory holding
     most rows) took seconds-to-minutes just to open the tree.
     Children/roots accumulate reversed and are sorted below
     (compare_nodes tie-breaks by id, so order is unchanged). *)
  let capacity = ref 64 in
  let nodes =
    ref
      (Array.make !capacity
         {
           id = -1;
           name = "";
           parent = None;
           children = [];
           depth = 0;
           kind = `File;
           file_index = None;
         })
  in
  let count = ref 0 in
  let roots = ref [] in
  let directory_by_path = Hashtbl.create 16 in
  let add_node ~name ~parent ~depth ~kind ~file_index =
    if !count >= !capacity then begin
      let bigger = Array.make (!capacity * 2) (!nodes).(0) in
      Array.blit !nodes 0 bigger 0 !count;
      nodes := bigger;
      capacity := !capacity * 2
    end;
    let id = !count in
    incr count;
    let node =
      { id; name; parent; children = []; depth; kind; file_index }
    in
    (!nodes).(id) <- node;
    (match parent with
     | None -> roots := id :: !roots
     | Some parent_id ->
         let parent_node = (!nodes).(parent_id) in
         parent_node.children <- id :: parent_node.children);
    id
  in
  List.iteri
    (fun file_index file ->
      let segments =
        String.split_on_char '/' file.file |> List.filter (fun s -> s <> "")
      in
      match segments with
      | [] -> ()
      | _ ->
          let dirs = List.filteri (fun i _ -> i < List.length segments - 1) segments in
          let parent, depth =
            List.fold_left
              (fun (parent, depth, path) segment ->
                let path = if path = "" then segment else path ^ "/" ^ segment in
                match Hashtbl.find_opt directory_by_path path with
                | Some id -> (Some id, depth + 1, path)
                | None ->
                    let id =
                      add_node ~name:segment ~parent ~depth
                        ~kind:`Directory ~file_index:None
                    in
                    Hashtbl.replace directory_by_path path id;
                    (Some id, depth + 1, path))
              (None, 0, "") dirs
            |> fun (parent, depth, _) -> (parent, depth)
          in
          ignore
            (add_node
               ~name:(List.nth segments (List.length segments - 1))
               ~parent ~depth ~kind:`File ~file_index:(Some file_index)))
    files;
  let nodes = Array.sub !nodes 0 !count in
  (* compareFileTreeNodes name < is JS string order: UTF-16 code
     units, so an astral name (lead surrogate D800-DBFF) sorts
     before a BMP name at E000+, unlike UTF-8 byte order.
     Units decode once per node, not per comparison. *)
  let utf16_units name =
    Tui_util.codepoints name
    |> List.concat_map (fun (cp, _) ->
           if cp >= 0x10000 then
             let v = cp - 0x10000 in
             [ 0xD800 + (v lsr 10); 0xDC00 + (v land 0x3FF) ]
           else [ cp ])
  in
  let units = Array.map (fun node -> utf16_units node.name) nodes in
  let compare_nodes left right =
    let a = nodes.(left) and b = nodes.(right) in
    if a.kind <> b.kind then if a.kind = `Directory then -1 else 1
    else
      match compare units.(left) units.(right) with
      | 0 -> compare left right
      | order -> order
  in
  let roots = List.sort compare_nodes !roots in
  Array.iter
    (fun node -> node.children <- List.sort compare_nodes node.children)
    nodes;
  { roots; nodes }

let rec collapsed_chain tree id =
  let node = tree.nodes.(id) in
  match node.children with
  | [ child ] when tree.nodes.(child).kind = `Directory ->
      node :: collapsed_chain tree child
  | _ -> [ node ]

(* flattenFileTree: single-child directory chains collapse into
   one "a/b/c" row; children show only when expanded (or when no
   expanded set is given). *)
let flatten_file_tree ?expanded tree =
  (* expanded as a set: List.mem per directory was O(dirs^2)
     on a tree with thousands of directories, per frame *)
  let expanded_set =
    Option.map
      (fun ids ->
        let set = Hashtbl.create 64 in
        List.iter (fun id -> Hashtbl.replace set id ()) ids;
        set)
      expanded
  in
  let rows = ref [] in
  let rec visit id depth =
    let node = tree.nodes.(id) in
    match node.kind with
    | `File ->
        rows :=
          {
            row_id = node.id;
            row_depth = depth;
            row_kind = `File;
            row_name = node.name;
            row_file_index = node.file_index;
          }
          :: !rows
    | `Directory ->
        let chain = collapsed_chain tree id in
        let last = List.nth chain (List.length chain - 1) in
        rows :=
          {
            row_id = node.id;
            row_depth = depth;
            row_kind = `Directory;
            row_name =
              String.concat "/" (List.map (fun n -> n.name) chain);
            row_file_index = node.file_index;
          }
          :: !rows;
        let is_expanded =
          match expanded_set with
          | None -> true
          | Some set -> Hashtbl.mem set node.id
        in
        if is_expanded then
          List.iter (fun child -> visit child (depth + 1)) last.children
  in
  List.iter (fun root -> visit root 0) tree.roots;
  List.rev !rows

let all_expanded_directories tree =
  Array.to_list tree.nodes
  |> List.filter (fun node -> node.kind = `Directory)
  |> List.map (fun node -> node.id)

let toggle_directory tree expanded selected =
  match selected with
  | Some id
    when id >= 0 && id < Array.length tree.nodes
         && tree.nodes.(id).kind = `Directory ->
      if List.mem id expanded then List.filter (fun x -> x <> id) expanded
      else id :: expanded
  | _ -> expanded

(* Ancestor directories of a file node (fileTreeFileSelection). *)
let file_parent_directories tree file_index =
  match
    Array.to_list tree.nodes
    |> List.find_opt (fun node ->
           node.kind = `File && node.file_index = Some file_index)
  with
  | None -> []
  | Some node ->
      let rec go acc = function
        | None -> acc
        | Some parent -> go (parent :: acc) tree.nodes.(parent).parent
      in
      go [] node.parent

let ordered_patch_file_indexes rows =
  List.filter_map (fun row -> row.row_file_index) rows

(* patchFileIndexes: orderedPatchFileIndexes(flattenFileTree(tree))
   with NO expanded set, so collapsing a directory in the tree
   never removes its files from the patch list or from file/hunk
   navigation. *)
let patch_file_indexes files =
  ordered_patch_file_indexes (flatten_file_tree (build_file_tree files))

(* singlePatchFileIndex: selected ?? current ?? first *)
let single_patch_file_index selected current first =
  match selected with
  | Some _ -> selected
  | None -> ( match current with Some _ -> current | None -> first)

let move_patch_file_index indexes current offset =
  match indexes with
  | [] -> None
  | _ -> (
      let position =
        match current with
        | None -> -1
        | Some current ->
            let rec find i = function
              | [] -> -1
              | x :: _ when x = current -> i
              | _ :: rest -> find (i + 1) rest
            in
            find 0 indexes
      in
      if position = -1 then Some (List.hd indexes)
      else
        Some
          (List.nth indexes
             (max 0 (min (List.length indexes - 1) (position + offset)))))

let show_file_tree enabled file_count = enabled && file_count > 0

(* diff-viewer-file-tree.tsx / tree.rs pane: a top-edge row, the
   source header one row down, a blank margin row, then the
   scroll rows; the help footer (when diff.help is bound) is a
   blank row, the "? help" row and a blank row above the pane's
   bottom padding row. Rows the scroll window can show in a
   pane [height] tall. *)
let diff_tree_visible_rows ~height ~help =
  max 0 (height - if help then 7 else 4)

(* ui/file-path.tsx truncateFilePath: the shared implementation
   in Tui_util (the sidebar footer path uses it too). This module
   used to carry a second copy whose UNC handling diverged: it
   treated a lone "//host" or "\\host" as a UNC root and split
   a mixed-separator UNC ("//host/share\file",
   "\\host/share/file") on one separator only, while the
   original unc regex needs host and share and allows either
   separator between them (file-path.tsx:35-47). *)
let truncate_file_path = Tui_util.truncate_file_path

(* diff-viewer-file-tree.tsx truncateDirectoryChain: collapsed
   chains drop whole leading segments ("a/b/c/d" -> "…/c/d"). *)
let truncate_directory_chain name max_width =
  if Tui.text_width name <= max_width then name
  else
    let rec go kept width = function
      | [] -> kept
      | segment :: rest ->
          let next =
            Tui.text_width segment + if kept = [] then 0 else 1
          in
          if width + next > max_width then kept
          else go (segment :: kept) (width + next) rest
    in
    let kept =
      go [] (Tui.text_width "…/")
        (List.rev (String.split_on_char '/' name))
    in
    if kept = [] then truncate_file_path name max_width
    else "…/" ^ String.concat "/" kept

(* diff-viewer.tsx file heading / view.rs heading_line: the
   card is inset (FULL_INSET 2, compact flush), heading
   paddingLeft compact 2 / full 1 and paddingRight 1, the path
   (FilePath, maxWidth patchPaneWidth - countsWidth - 2) grows
   and the reviewed check, then Image or +additions -deletions,
   sit at the right edge with gap 1 between segments.
   countsWidth is 6 for an image, else the digit counts + 5,
   plus 2 when reviewed. [width] is the body column the card
   row paints in (patch pane plus both insets when full).
   The pre-truncation budget is pane - countsWidth - 2 in both
   modes, but the compact row's extra left padding cell leaves
   only pane - countsWidth - 3 for the path, and the layout
   cuts the (only shrinkable) path node to fit; reserve that
   cell here so the painted line is exactly [width] cells. *)
let diff_heading_line ~width ~compact ~reviewed (file : diff_file) =
  let image = is_diff_image_file file.file in
  let counts =
    (if reviewed then "✓ " else "")
    ^
    if image then "Image"
    else Printf.sprintf "+%d -%d" file.additions file.deletions
  in
  let counts_width =
    (if image then 6
     else
       String.length (string_of_int file.additions)
       + String.length (string_of_int file.deletions)
       + 5)
    + if reviewed then 2 else 0
  in
  let inset = if compact then 0 else 2 in
  let pane = width - (inset * 2) in
  let path =
    truncate_file_path file.file
      (max 1 (pane - counts_width - if compact then 3 else 2))
  in
  let left = inset + if compact then 2 else 1 in
  let right = inset + 1 in
  let gap =
    max 1
      (width - left - right - Tui.text_width path
     - Tui.text_width counts)
  in
  String.make left ' ' ^ path ^ String.make gap ' ' ^ counts
  ^ String.make right ' '

(* diffs/tree.rs pane row status: the item is looked up first,
   so a row whose file index is out of range shows no status at
   all -- the reviewed checkmark only replaces a real file's
   M/A/D/?, it never stands alone. *)
let tree_row_status (files : diff_file list) row ~reviewed =
  match row.row_file_index with
  | None -> ""
  | Some index -> (
      match List.nth_opt files index with
      | None -> ""
      | Some file ->
          if reviewed then "✓"
          else
            match file.status with
            | "modified" -> "M"
            | "added" -> "A"
            | "deleted" -> "D"
            | _ -> "?")

(* diff-viewer.tsx layout constants: FILE_TREE_MIN_WIDTH 30,
   FULL_INSET 2, SESSION_PANEL_SPLIT_MIN_WIDTH 108 (64+44);
   narrower full screens use the compact panel layout (no file
   tree, flush cards, footer). Docked panels are always compact;
   the ococ panel is the full-screen route. *)
let diff_full_layout_min_width = 30 + (2 * 2) + (108 / 2)

let diff_compact width = width < diff_full_layout_min_width

(* fileTreeWidth: clamp(width/4, 30, 40); patchPaneWidth subtracts
   the tree (when shown) and the card inset on both sides
   (FULL_INSET=2, compact 0); split view needs MIN_SPLIT_WIDTH=100
   of patch pane, not of terminal. *)
let diff_file_tree_width width = max 30 (min 40 (width / 4))

let diff_patch_pane_width ~width ~tree =
  let inset = if diff_compact width then 0 else 2 in
  width - (if tree then diff_file_tree_width width else 0) - (inset * 2)

let diff_split_available ~width ~tree =
  diff_patch_pane_width ~width ~tree >= 100

let diff_needs_base mode = mode = "branch" || mode = "committed"

(* DiffViewerContent body switch: loading, error, unavailable,
   empty, else the patch list. Error wording splits on whether a
   base is still missing for a base-needing source. *)
(* A load failure after a base was reported (selected or
   resolved) reads "Base or diff unavailable" in the header but
   the body says reopen, not choose-a-base (diff-viewer.tsx:
   the choose wording is only for !sourceBase). The reported
   base rides in the detail string after a control separator so
   the source dialog can still name it and the base picker can
   mark its ref current. *)
let diff_detail_error ?reported () =
  match reported with
  | None -> "Base or diff unavailable"
  | Some (name, ref_) ->
      "Base or diff unavailable\001" ^ name ^ "\001" ^ ref_

(* diffs/base_branch.rs short(): strip ONE of refs/heads/ or
   refs/remotes/ (a local branch literally named
   "refs/remotes/main" keeps its name; the empty remainder of a
   bare "refs/heads/" is ""), never both in sequence. *)
let diff_base_short reference =
  let strip prefix =
    if String.starts_with ~prefix reference then
      Some
        (String.sub reference (String.length prefix)
           (String.length reference - String.length prefix))
    else None
  in
  match strip "refs/heads/" with
  | Some short -> short
  | None -> (
      match strip "refs/remotes/" with
      | Some short -> short
      | None -> reference)

let diff_detail_reported detail =
  match String.split_on_char '\001' detail with
  | [ "Base or diff unavailable"; name; ref_ ] -> Some (name, ref_)
  | _ -> None

let diff_detail_display detail =
  match diff_detail_reported detail with
  | Some _ -> "Base or diff unavailable"
  | None -> detail

type diff_body_state =
  | Diff_loading
  | Diff_error of string
  | Diff_unavailable
  | Diff_empty
  | Diff_files

let diff_body_state ~loading ~mode ~detail ~file_count =
  if loading then Diff_loading
  else if
    detail = Some "Diff unavailable"
    || (match detail with
        | Some detail ->
            diff_detail_display detail = "Base or diff unavailable"
        | None -> false)
  then
    Diff_error
      (if
         diff_needs_base mode && detail = Some "Base or diff unavailable"
       then
         "Could not load diff. Choose a base branch from Diff source, \
          or select Uncommitted."
       else "Could not load diff. Reopen the diff viewer to try again.")
  else if mode = "committed" && detail = Some "Base not reported" then
    Diff_unavailable
  else if file_count = 0 then Diff_empty
  else Diff_files

let diff_body_state_text = function
  | Diff_loading -> Some "Loading diff…"
  | Diff_error text -> Some text
  | Diff_unavailable ->
      Some
        "Committed comparison unavailable without base metadata. \
         Choose a base branch from Diff source."
  | Diff_empty -> Some "No changes to show"
  | Diff_files -> None

(* sourceDetail: turn error, working vs HEAD, error, resolving,
   base not reported, vs <base>. *)
let diff_source_detail ~loading ~mode ~detail =
  match mode with
  | "turn" ->
      if detail = Some "Diff unavailable" then detail else None
  | "working" -> Some "vs HEAD"
  | _ ->
      if
        match detail with
        | Some detail ->
            diff_detail_display detail = "Base or diff unavailable"
        | None -> false
      then Some "Base or diff unavailable"
      else if loading then Some "Resolving diff…"
      else detail

(* DiffViewerHelpDialog groups. Each row: shortcut ids (first
   binding of each, joined " / "; a lone id lists all its
   bindings) or a literal, plus the label. Tree/fullscreen rows
   only appear when those surfaces exist; the reviewed row label
   depends on single-patch. *)
type diff_help_row = {
  help_ids : string list;
  help_all_bindings : bool;
  help_literal : string option;
  help_label : string;
}

let diff_help_row ?(all = false) ?literal ids label =
  {
    help_ids = ids;
    help_all_bindings = all;
    help_literal = literal;
    help_label = label;
  }

let diff_help_groups ~single ~tree ~fullscreen =
  [
    ( "Review",
      [
        diff_help_row ~all:true [ "diff.next_file" ] "Next file";
        diff_help_row ~all:true [ "diff.previous_file" ] "Previous file";
        diff_help_row [ "diff.mark_reviewed" ]
          (if single then "Review + next / reopen"
           else "Review + collapse / reopen");
        diff_help_row
          [ "diff.next_hunk"; "diff.previous_hunk" ]
          "Next / previous change";
        diff_help_row ~literal:"right-click" []
          "File menu (heading or tree)";
      ] );
    ( "Scroll",
      [
        diff_help_row [ "diff.down"; "diff.up" ] "Down / up";
        diff_help_row
          [ "diff.half_page.down"; "diff.half_page.up" ]
          "Half page down / up";
        diff_help_row
          [ "diff.page.down"; "diff.page.up" ]
          "Page down / up";
        diff_help_row [ "diff.first"; "diff.last" ] "First / last";
      ] );
    ( "View",
      [
        diff_help_row [ "diff.toggle_view" ] "Split / unified";
        diff_help_row [ "diff.single_patch" ] "All files / single file";
      ]
      @ (if tree then
           [
             diff_help_row [ "diff.toggle_file_tree" ]
               "Show / hide file tree";
           ]
         else [])
      @ [ diff_help_row [ "diff.switch_source" ] "Switch diff source" ]
      @ (if fullscreen then
           [
             diff_help_row [ "diff.toggle_fullscreen" ]
               "Full screen / split view";
           ]
         else [])
      @ [
          diff_help_row ~all:true [ "diff.close" ] (I18n.tr "Close diff viewer");
        ] );
  ]

(* Help dialog scroll height: groups of title+rows with a blank
   gap between, capped at terminal height - 6. *)
let diff_help_height ~terminal_height groups =
  let content =
    List.fold_left
      (fun acc (_, rows) -> acc + List.length rows + 2)
      (-1) groups
  in
  max 1 (min (terminal_height - 6) content)

(* Rendered diff body: per visible file a header row (file,
   +additions -deletions, reviewed mark) then patch lines.
   Returns lines plus (file_index, header_line) and
   (file_index, hunk_index, line) anchors for jump navigation,
   mirroring patchNode/hunk node positions. *)
let diff_body_lines_mode ~mode ~files ~visible ~reviewed
    ?(terminal_height = 24) ?(previews = []) ?(width = 80)
    ?(compact = false) () =
  let lines = ref [] in
  let line_count = ref 0 in
  let file_anchors = ref [] in
  let hunk_anchors = ref [] in
  let hunk_count = ref 0 in
  (* counters, not List.length per hunk: that made opening a
     large Review diff O(n^2) (2.6.1 #72027 frame-spike class) *)
  let push line =
    lines := line :: !lines;
    incr line_count
  in
  List.iter
    (fun file_index ->
      match List.nth_opt files file_index with
      | None -> ()
      | Some file ->
          let header_line = !line_count in
          file_anchors := (file_index, header_line) :: !file_anchors;
          let is_reviewed = List.mem file.file reviewed in
          push
            (diff_heading_line ~width ~compact ~reviewed:is_reviewed
               file);
          (* a reviewed file collapses to its header card; a
             patch-less / committed-image file shows its fallback
             line; neither contributes hunk anchors *)
          let patch_lines =
            if is_reviewed then []
            else if diff_previewed ~mode file then
              diff_image_body_lines ~terminal_height
                (List.assoc_opt file.file previews)
            else
              match diff_file_fallback ~mode file with
              | Some text -> [ text ]
              | None -> String.split_on_char '\n' file.patch
          in
          List.iter
            (fun line ->
              if Tui_util.parse_hunk_header line <> None then begin
                hunk_anchors :=
                  (file_index, !hunk_count, !line_count)
                  :: !hunk_anchors;
                incr hunk_count
              end;
              push line)
            patch_lines;
          push "")
    visible;
  ( List.rev !lines,
    List.rev !file_anchors,
    (* renumber hunks per file *)
    let counts = Hashtbl.create 8 in
    List.rev !hunk_anchors
    |> List.map (fun (file_index, _, line) ->
           let n = Option.value (Hashtbl.find_opt counts file_index) ~default:0 in
           Hashtbl.replace counts file_index (n + 1);
           (file_index, n, line)) )

let diff_body_lines ~files ~visible ~reviewed =
  diff_body_lines_mode ~mode:"branch" ~files ~visible ~reviewed ()

(* jumpRelativeHunk: from the selected hunk when the scroll
   position still matches, else first hunk below / last above
   the viewport top (contentTop = scrollTop + header height 2). *)
let jump_hunk ~anchors ~selected ~scroll_top offset =
  let sorted =
    List.sort (fun (_, _, a) (_, _, b) -> compare a b) anchors
  in
  let selected_index =
    match selected with
    | Some (file_index, hunk_index, selected_scroll)
      when selected_scroll = scroll_top ->
        let rec find i = function
          | [] -> -1
          | (f, h, _) :: _ when f = file_index && h = hunk_index -> i
          | _ :: rest -> find (i + 1) rest
        in
        find 0 sorted
    | _ -> -1
  in
  let content_top = scroll_top + 2 in
  if selected_index <> -1 then
    (* hunks[selectedIndex + offset]: past either end is a no-op,
       never a fallback scan to another hunk *)
    if selected_index + offset < 0 then None
    else List.nth_opt sorted (selected_index + offset)
  else if offset = 1 then
    List.find_opt (fun (_, _, line) -> line > content_top) sorted
  else
    List.rev sorted
    |> List.find_opt (fun (_, _, line) -> line < content_top)

(* Split view (patch-diff.tsx view=split): old/new columns side
   by side. Within a hunk, a run of deletions pairs line-by-line
   with the following run of additions (shorter side blank),
   context lines appear in both columns, file/hunk headers span
   the full width. Columns are half the pane width each. *)
let split_diff_lines ~width lines =
  let half = max 1 ((width - 3) / 2) in
  let pad text =
    let text = Tui.truncate half text in
    text ^ String.make (max 0 (half - Tui.text_width text)) ' '
  in
  let pair left right = pad left ^ " │ " ^ pad right in
  let is_del line =
    starts_with line "-" && not (starts_with line "---")
  in
  let is_add line =
    starts_with line "+" && not (starts_with line "+++")
  in
  let rec go acc = function
    | [] -> List.rev acc
    | line :: rest when is_del line || is_add line ->
        (* one change run: deletions and additions may interleave;
           they pair in order, shorter side blank *)
        let rec take dels adds = function
          | l :: tail when is_del l -> take (l :: dels) adds tail
          | l :: tail when is_add l -> take dels (l :: adds) tail
          | tail -> (List.rev dels, List.rev adds, tail)
        in
        let dels, adds, rest = take [] [] (line :: rest) in
        let rows =
          List.init (max (List.length dels) (List.length adds)) (fun i ->
              pair
                (Option.value (List.nth_opt dels i) ~default:"")
                (Option.value (List.nth_opt adds i) ~default:""))
        in
        go (List.rev_append rows acc) rest
    | line :: rest
      when starts_with line "diff --git" || starts_with line "---"
           || starts_with line "+++" || starts_with line "@@"
           || starts_with line "index " || starts_with line "new file"
           || starts_with line "deleted file" || starts_with line "\\ "
           || line = "" ->
        go (line :: acc) rest
    | line :: rest ->
        (* context line: both columns *)
        let text =
          if starts_with line " " then
            String.sub line 1 (String.length line - 1)
          else line
        in
        go (pair text text :: acc) rest
  in
  go [] lines

(* ---------- plugins dialog (plugins.tsx) ---------- *)

type plugin_entry = {
  key : string;
  runtime : [ `Tui | `Server ];
  internal : bool;
  id : string option;
  target : string;
  status : string; (* active | inactive | failed *)
  error : string option;
  error_ref : string option; (* server failed state.ref *)
  version : string option;
  outdated : bool;
  updating : bool;
  local : bool;
  package_target : string option;
}

let plugin_label entry =
  match entry.id with Some id -> id | None -> entry.target

let plugin_is_local_target target =
  starts_with target "file://" || starts_with target "./"
  || starts_with target "../"
  || (String.length target > 0 && target.[0] = '/')

let display_version version =
  let is_hex c =
    (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')
  in
  let length = String.length version in
  if (length = 40 || length = 64) && String.for_all is_hex version then
    String.sub version 0 7
  else version

(* footer(): non-active status, local, package version,
   update available — joined ", ". *)
let plugin_footer entry =
  let details =
    (if entry.status = "active" then [] else [ entry.status ])
    @ (if entry.local then [ "local" ] else [])
    @ (match entry.version with
       | Some version -> [ display_version version ]
       | None -> [])
    @ if entry.outdated then [ "update available" ] else []
  in
  match details with [] -> None | _ -> Some (String.concat ", " details)

let plugin_updatable entry =
  entry.runtime = `Server && entry.package_target <> None && entry.outdated
  && not entry.updating

(* entries(): TUI builtins+external sorted by label, then server
   entries sorted by label, both label.localeCompare (plugins.tsx
   entries(); cli-rs plugins/manager.rs rows()), not byte order:
   "apple" precedes "Banana", digits precede letters. Internal
   entries hide unless shown or failed. *)
let sort_plugin_entries entries =
  let by_label a b =
    Fuzzy.locale_compare (plugin_label a) (plugin_label b)
  in
  (* user 2026-12-30: available and failed in separate
     sections, so a broken old plugin (codex-skin etc.)
     never mixes into the usable list. Order matches the
     dialog categories TUI Available / TUI Failed /
     Server Available / Server Failed. *)
  let group runtime failed =
    entries
    |> List.filter (fun e ->
           e.runtime = runtime && (e.status = "failed") = failed)
    |> List.stable_sort by_label
  in
  group `Tui false @ group `Tui true @ group `Server false
  @ group `Server true

let visible_plugin_entries ~show_internal entries =
  List.filter
    (fun entry ->
      show_internal || not entry.internal || entry.status = "failed")
    entries

(* Entries from Plugin.info inventory (plugins.tsx): a package
   with a TUI part gets a TUI row (external list), a package with
   a server part (or failed) gets a Server row; both parts = both
   rows, as the original TUI registry and plugin.list are separate
   inventories over the same packages. *)
let plugin_entries_of_infos (infos : Plugin.info list) =
  (* dedup first: same id via config + discovery (or two
     installed copies) is one TUI row + one Server row, never
     two identical rows sharing a dialog key *)
  Plugin.dedup_infos infos
  |> List.concat_map (fun (info : Plugin.info) ->
         let target, version, outdated, updating, package_target, local =
           match info.source with
           | Plugin.Package { target; version; outdated; updating } ->
               (target, version, outdated, updating, Some target, false)
           | Plugin.Local path ->
               (* release tarballs carry VERSION/manifest.json:
                  show the installed version so an update is
                  verifiable in the panel (user 2026-12-30) *)
               ( path,
                 Plugin_ocaml.read_version path,
                 false,
                 false,
                 None,
                 true )
           | Plugin.Builtin -> ("builtin", None, false, false, None, false)
           | Plugin.Sdk -> ("sdk", None, false, false, None, false)
         in
         let status, error, error_ref =
           match info.state with
           | Plugin.Active -> ("active", None, None)
           | Plugin.Failed { error; ref_ } -> ("failed", Some error, ref_)
         in
         let base =
           {
             key = "";
             runtime = `Server;
             internal = info.source = Plugin.Builtin;
             id = info.id;
             target;
             status;
             error;
             error_ref;
             version;
             outdated;
             updating;
             local;
             package_target;
           }
         in
         let label = match info.id with Some id -> id | None -> target in
         (if info.features.tui then
            [
              {
                base with
                key = "tui:" ^ label;
                runtime = `Tui;
                error_ref = None;
                outdated = false;
                updating = false;
                package_target = None;
              };
            ]
          else [])
         @
         if info.features.server || status = "failed" then
           [ { base with key = "server:" ^ label } ]
         else [])

(* Built-in TUI plugins in the original's registration (palette)
   order (tui plugins/host.rs builtins(): the in-crate plugins,
   then the external renderers supplied by the cli -- mermaid as
   opencode.merman and latex -- then diffs last).
   opencode.plugins (the manager) is registered too but excluded
   from its own list (manager.rs rows()). *)
let builtin_tui_plugins =
  [
    "opencode.home.footer";
    "opencode.prompt.footer";
    "opencode.btw";
    "opencode.sidebar.context";
    "opencode.sidebar.limit";
    "opencode.sidebar.mcp";
    "opencode.sidebar.todo";
    "opencode.sidebar.footer";
    "opencode.notifications";
    "opencode.plugins";
    "opencode.stats";
    "opencode.merman";
    "opencode.latex";
    "opencode.diffs";
  ]

let builtin_plugin_entries ~active =
  builtin_tui_plugins
  |> List.filter (fun id -> id <> "opencode.plugins")
  |> List.map (fun id ->
         {
           key = "tui:" ^ id;
           runtime = `Tui;
           internal = true;
           id = Some id;
           target = id;
           status = (if List.mem id active then "active" else "inactive");
           error = None;
           error_ref = None;
           version = None;
           outdated = false;
           updating = false;
           local = false;
           package_target = None;
         })

(* ---------- stats poster (stats.tsx / stats-data.ts) ---------- *)

type stats_input = {
  tokens : float;
  streak : int;
  active_days : int;
  sessions : int;
  activity : Stats_debug.activity list;
  range_from_ms : float;
  range_to_ms : float;
}

(* Intl.NumberFormat en-US compact, maximumFractionDigits 1:
   999, 1K, 1.2K, 3.4M, 5.6B, 7.8T (uppercase suffixes). *)
let stats_number value =
  let trim_decimal v =
    let s = Printf.sprintf "%.1f" v in
    if starts_with (String.sub s (max 0 (String.length s - 2)) (min 2 (String.length s))) ".0"
       && String.length s >= 2
       && String.sub s (String.length s - 2) 2 = ".0"
    then String.sub s 0 (String.length s - 2)
    else s
  in
  let abs = abs_float value in
  if abs >= 1e12 then trim_decimal (value /. 1e12) ^ "T"
  else if abs >= 1e9 then trim_decimal (value /. 1e9) ^ "B"
  else if abs >= 1e6 then trim_decimal (value /. 1e6) ^ "M"
  else if abs >= 1e3 then trim_decimal (value /. 1e3) ^ "K"
  else string_of_int (int_of_float (floor (value +. 0.5)))

let digit_rows = function
  | '0' -> Some [ "111"; "101"; "101"; "101"; "111" ]
  | '1' -> Some [ "010"; "110"; "010"; "010"; "111" ]
  | '2' -> Some [ "111"; "001"; "111"; "100"; "111" ]
  | '3' -> Some [ "111"; "001"; "111"; "001"; "111" ]
  | '4' -> Some [ "101"; "101"; "111"; "001"; "001" ]
  | '5' -> Some [ "111"; "100"; "111"; "001"; "111" ]
  | '6' -> Some [ "111"; "100"; "111"; "101"; "111" ]
  | '7' -> Some [ "111"; "001"; "010"; "010"; "010" ]
  | '8' -> Some [ "111"; "101"; "111"; "101"; "111" ]
  | '9' -> Some [ "111"; "101"; "111"; "001"; "111" ]
  | '.' -> Some [ "0"; "0"; "0"; "0"; "1" ]
  | 'K' -> Some [ "101"; "110"; "100"; "110"; "101" ]
  | 'M' -> Some [ "10001"; "11011"; "10101"; "10001"; "10001" ]
  | 'B' -> Some [ "110"; "101"; "110"; "101"; "110" ]
  | 'T' -> Some [ "111"; "010"; "010"; "010"; "010" ]
  | _ -> None

let big_number_lines number =
  let letters =
    List.init (String.length number) (fun i -> digit_rows number.[i])
  in
  if List.exists (fun l -> l = None) letters then None
  else
    let letters = List.map Option.get letters in
    Some
      (List.init 5 (fun row ->
           letters
           |> List.map (fun char ->
                  let cells = List.nth char row in
                  String.concat ""
                    (List.init (String.length cells) (fun i ->
                         if cells.[i] = '1' then "██" else "  ")))
           |> String.concat "  "))

let month_short =
  [| "Jan"; "Feb"; "Mar"; "Apr"; "May"; "Jun"; "Jul"; "Aug"; "Sep"; "Oct";
     "Nov"; "Dec" |]

(* Intl.DateTimeFormat en-US {month:short, year:numeric}
   formatRange: "Jan – Dec 2026" / "Dec 2025 – Jan 2026" /
   same month "Jan 2026". *)
let stats_dates ~from_ms ~to_ms =
  let from = Unix.localtime (from_ms /. 1000.) in
  let to_ = Unix.localtime (max from_ms (to_ms -. 1.) /. 1000.) in
  let fy = from.Unix.tm_year + 1900 and ty = to_.Unix.tm_year + 1900 in
  if fy = ty && from.Unix.tm_mon = to_.Unix.tm_mon then
    Printf.sprintf "%s %d" month_short.(from.Unix.tm_mon) fy
  else if fy = ty then
    Printf.sprintf "%s – %s %d" month_short.(from.Unix.tm_mon)
      month_short.(to_.Unix.tm_mon) fy
  else
    Printf.sprintf "%s %d – %s %d" month_short.(from.Unix.tm_mon) fy
      month_short.(to_.Unix.tm_mon) ty

let pad_right text width =
  let w = Tui.text_width text in
  if w >= width then text else text ^ String.make (width - w) ' '

let center_line width text =
  let w = Tui.text_width text in
  if w >= width then text
  else
    let left = (width - w) / 2 in
    String.make left ' ' ^ text ^ String.make (width - w - left) ' '

(* StatsPoster lines at poster width (max 12, min 110,
   terminal width - 8); compact when terminal height < 38
   (logo hidden, gap 1). Logo lines are caller-rendered. *)
let stats_poster_lines ~terminal_width ~terminal_height ~logo_lines stats =
  let width = max 12 (min 110 (terminal_width - 8)) in
  let compact = terminal_height < 38 in
  let gap = if compact then [ "" ] else [ ""; "" ] in
  let number = stats_number stats.tokens in
  let header =
    if width < 44 then [ "opencode / stats"; stats_dates ~from_ms:stats.range_from_ms ~to_ms:stats.range_to_ms ]
    else
      let dates =
        stats_dates ~from_ms:stats.range_from_ms ~to_ms:stats.range_to_ms
      in
      [
        pad_right "opencode / stats"
          (max 0 (width - Tui.text_width dates))
        ^ dates;
      ]
  in
  let large =
    match big_number_lines number with
    | Some lines
      when List.for_all (fun l -> Tui.text_width l <= width) lines ->
        lines
    | _ -> [ number ]
  in
  let calendar =
    Stats_debug.activity_calendar ~activity:stats.activity
      ~from_ms:stats.range_from_ms ~to_ms:stats.range_to_ms
      ~max_weeks:((width - 4) / 2)
  in
  let months_line =
    "    "
    ^ (calendar.months
       |> List.map (fun (label, span) ->
              pad_right
                (if String.length label <= span * 2 then label else "")
                (span * 2))
       |> String.concat "")
  in
  let day_rows =
    [ "M"; "T"; "W"; "T"; "F"; "S"; "S" ]
    |> List.mapi (fun day label ->
           label ^ "   "
           ^ (calendar.weeks
              |> List.map (fun week ->
                     let level = List.nth week day in
                     if level < 0 then "  "
                     else if level = 0 then "· "
                     else "■ ")
              |> String.concat ""))
  in
  let metrics =
    [
      (stats_number (float_of_int stats.streak) ^ " days", "best streak");
      (stats_number (float_of_int stats.active_days), "active days");
      (stats_number (float_of_int stats.sessions), "sessions");
    ]
  in
  let metric_lines =
    let cell = max 1 (width / 3) in
    [
      metrics
      |> List.map (fun (value, _) -> center_line cell value)
      |> String.concat "";
      metrics
      |> List.map (fun (_, label) -> center_line cell label)
      |> String.concat "";
    ]
  in
  header @ gap
  @ (if compact then [] else logo_lines @ gap)
  @ List.map (center_line width) large
  @ [ center_line width "TOKENS" ]
  @ gap
  @ [ center_line width (String.trim months_line) ]
  @ List.map (center_line width) day_rows
  @ (if calendar.clipped then
       [
         center_line width
           (Printf.sprintf "Your last %d weeks"
              (List.length calendar.weeks));
       ]
     else [])
  @ gap @ metric_lines @ gap
  @ [ pad_right "" (max 0 (width - String.length "opencode.ai")) ^ "opencode.ai" ]

(* Aggregate poster input from stored sessions (experimental
   session.stats year-to-date shape): tokens from assistant
   messages, activity steps per local day, streak = longest run
   of active days, sessions = root sessions in range. *)
(* [load_history] materializes a listed (possibly metadata-only)
   session's history for the scan; default is the session itself. *)
let stats_of_sessions ?(load_history = fun session -> Some session) ~from_ms
    ~to_ms (sessions : Session.t list) =
  let tokens = ref 0. in
  let activity = Hashtbl.create 64 in
  let in_range ms =
    let ms = Int64.to_float ms in
    ms >= from_ms && ms < to_ms
  in
  let counted_sessions =
    List.filter
      (fun (s : Session.t) -> s.parentID = None && in_range s.time_created)
      sessions
  in
  List.iter
    (fun (listed : Session.t) ->
      let session = Option.value (load_history listed) ~default:listed in
      List.iter
        (fun message ->
          match message with
          | Message.Assistant m when in_range m.base.time_created ->
              let lt =
                Unix.localtime (Int64.to_float m.base.time_created /. 1000.)
              in
              let day =
                Printf.sprintf "%04d-%02d-%02d" (lt.tm_year + 1900)
                  (lt.tm_mon + 1) lt.tm_mday
              in
              Hashtbl.replace activity day
                (1 + Option.value (Hashtbl.find_opt activity day) ~default:0);
              (match m.tokens with
               | Some t ->
                   tokens :=
                     !tokens +. t.input +. t.output +. t.reasoning
                     +. t.cache_read +. t.cache_write
               | None -> ())
          | _ -> ())
        (Session.history session))
    sessions;
  let days =
    Hashtbl.fold (fun day steps acc -> (day, steps) :: acc) activity []
    |> List.sort (fun (a, _) (b, _) -> String.compare a b)
  in
  let ordinal_of_day day =
    let y = int_of_string (String.sub day 0 4) in
    let m = int_of_string (String.sub day 5 2) in
    let d = int_of_string (String.sub day 8 2) in
    Stats_debug.days_from_civil y m d
  in
  let streak =
    let rec go best run prev = function
      | [] -> max best run
      | (day, _) :: rest ->
          let ordinal = ordinal_of_day day in
          let run = if prev = Some (ordinal - 1) then run + 1 else 1 in
          go (max best run) run (Some ordinal) rest
    in
    go 0 0 None days
  in
  {
    tokens = !tokens;
    streak;
    active_days = List.length days;
    sessions = List.length counted_sessions;
    activity =
      List.map (fun (date, steps) -> { Stats_debug.date; steps }) days;
    range_from_ms = from_ms;
    range_to_ms = to_ms;
  }

(* ---------- home update notification (routes/home.tsx) ---------- *)

type update_notification = {
  kind : [ `Available | `Installed ];
  version : string;
  remote : bool;
}

(* UpdateNotification text: "/update to install vX",
   "/exit restart to use vX", remote available shows
   "remote server update available" (remote installed hidden). *)
let update_notification_text notification =
  if notification.remote then
    match notification.kind with
    | `Available -> Some "remote server update available"
    | `Installed -> None
  else
    Some
      (match notification.kind with
       | `Available -> "/update to install v" ^ notification.version
       | `Installed -> "/exit restart to use v" ^ notification.version)

(* ---------- embedded terminal screen (terminal-pane.tsx) ---------- *)

(* Cell grid fed by pty output. Handles printable UTF-8, CR/LF/
   BS/TAB/BEL, CSI cursor movement/erase/insert/delete lines and
   chars, scroll regions ignored, OSC/DCS/APC strings skipped,
   SGR tracked per cell, OSC 0/2 title captured.
   Scrollback keeps the last [scrollback] lines above the grid. *)
(* cell = text + SGR parameter string ("" = default); the pane
   re-emits SGR runs so program colors survive (terminal-pane.tsx
   theme palette is the terminal default fg/bg) *)
type vt = {
  mutable cols : int;
  mutable rows : int;
  mutable grid : (string * string) array array;
  mutable cx : int;
  mutable cy : int;
  (* styled rows above the grid, oldest first *)
  mutable scrollback : (string * string) array list;
  (* wheel view: rows scrolled back from the live bottom *)
  mutable view_offset : int;
  mutable pending : string;
  mutable sgr : string;
  mutable title : string option;
  (* DEC private / ANSI modes the child can set (pane.rs
     TerminalView): alternate screen, scroll region, wrap
     pending, application cursor keys, bracketed paste and
     mouse reporting all change what the pane shows or sends *)
  mutable alt_grid : (string * string) array array option;
  mutable saved_cursor : (int * int * string) option;
  mutable scroll_top : int;
  mutable scroll_bottom : int;
  mutable wrap_pending : bool;
  mutable autowrap : bool;
  mutable insert_mode : bool;
  mutable origin_mode : bool;
  mutable app_cursor : bool;
  mutable bracketed_paste : bool;
  mutable mouse_mode : int;
  mutable mouse_sgr : bool;
  mutable alt_scroll : bool;
  mutable cursor_visible : bool;
  mutable scrolled : int;
  (* OSC 4/10/11 palette state: the theme palette written into
     the embedded terminal, child overrides, and query replies
     owed to the pty *)
  mutable palette : Tui_theme.color array option;
  mutable palette_fg : Tui_theme.color option;
  mutable palette_bg : Tui_theme.color option;
  mutable responses : string list;
}

let vt_create ~cols ~rows =
  let cols = max 1 cols and rows = max 1 rows in
  {
    cols;
    rows;
    grid = Array.init rows (fun _ -> Array.make cols (" ", ""));
    sgr = "";
    title = None;
    cx = 0;
    cy = 0;
    scrollback = [];
    view_offset = 0;
    pending = "";
    alt_grid = None;
    saved_cursor = None;
    scroll_top = 0;
    scroll_bottom = rows - 1;
    wrap_pending = false;
    autowrap = true;
    insert_mode = false;
    origin_mode = false;
    app_cursor = false;
    bracketed_paste = false;
    mouse_mode = 0;
    mouse_sgr = false;
    alt_scroll = true;
    cursor_visible = true;
    scrolled = 0;
    palette = None;
    palette_fg = None;
    palette_bg = None;
    responses = [];
  }

let vt_resize vt ~cols ~rows =
  let cols = max 1 cols and rows = max 1 rows in
  let grid =
    Array.init rows (fun y ->
        Array.init cols (fun x ->
            if y < vt.rows && x < vt.cols then vt.grid.(y).(x) else (" ", "")))
  in
  vt.cols <- cols;
  vt.rows <- rows;
  vt.grid <- grid;
  vt.cx <- min vt.cx (cols - 1);
  vt.cy <- min vt.cy (rows - 1);
  vt.scroll_top <- min vt.scroll_top (rows - 1);
  vt.scroll_bottom <- min vt.scroll_bottom (rows - 1);
  if vt.scroll_bottom < vt.scroll_top then begin
    vt.scroll_top <- 0;
    vt.scroll_bottom <- rows - 1
  end;
  vt.view_offset <- min vt.view_offset (List.length vt.scrollback);
  vt.wrap_pending <- false

let vt_blank_row vt = Array.make vt.cols (" ", "")

(* Scroll the region up; rows leaving a full-screen main-screen
   region enter scrollback, alternate-screen rows do not. *)
let vt_scroll_up vt =
  if vt.scroll_top = 0 && vt.alt_grid = None then begin
    vt.scrollback <- vt.scrollback @ [ vt.grid.(0) ];
    vt.scrolled <- vt.scrolled + 1;
    if List.length vt.scrollback > 1000 then
      vt.scrollback <-
        List.filteri
          (fun i _ -> i >= List.length vt.scrollback - 1000)
          vt.scrollback
  end;
  for y = vt.scroll_top to vt.scroll_bottom - 1 do
    vt.grid.(y) <- vt.grid.(y + 1)
  done;
  vt.grid.(vt.scroll_bottom) <- vt_blank_row vt

let vt_scroll_down vt =
  for y = vt.scroll_bottom downto vt.scroll_top + 1 do
    vt.grid.(y) <- vt.grid.(y - 1)
  done;
  vt.grid.(vt.scroll_top) <- vt_blank_row vt

let vt_newline vt =
  vt.wrap_pending <- false;
  if vt.cy = vt.scroll_bottom then vt_scroll_up vt
  else if vt.cy < vt.rows - 1 then vt.cy <- vt.cy + 1

let vt_reverse_index vt =
  vt.wrap_pending <- false;
  if vt.cy = vt.scroll_top then vt_scroll_down vt
  else if vt.cy > 0 then vt.cy <- vt.cy - 1

let vt_save_cursor vt = vt.saved_cursor <- Some (vt.cx, vt.cy, vt.sgr)

let vt_restore_cursor vt =
  match vt.saved_cursor with
  | Some (cx, cy, sgr) ->
      vt.cx <- min cx (vt.cols - 1);
      vt.cy <- min cy (vt.rows - 1);
      vt.sgr <- sgr;
      vt.wrap_pending <- false
  | None -> ()

let vt_enter_alt vt ~clear =
  if vt.alt_grid = None then begin
    vt.alt_grid <- Some vt.grid;
    vt.grid <-
      (if clear then Array.init vt.rows (fun _ -> vt_blank_row vt)
       else
         Array.init vt.rows (fun y ->
             Array.init vt.cols (fun x -> vt.grid.(y).(x))));
    vt.view_offset <- 0;
    vt.wrap_pending <- false
  end

let vt_exit_alt vt =
  match vt.alt_grid with
  | None -> ()
  | Some main ->
      let rows = Array.length main in
      vt.grid <-
        Array.init vt.rows (fun y ->
            Array.init vt.cols (fun x ->
                if y < rows && x < Array.length main.(y) then main.(y).(x)
                else (" ", "")));
      vt.alt_grid <- None;
      vt.view_offset <- 0;
      vt.wrap_pending <- false

let vt_put vt text =
  let width = max 1 (Tui.text_width text) in
  if vt.wrap_pending then begin
    vt.wrap_pending <- false;
    vt.cx <- 0;
    vt_newline vt
  end;
  if vt.cx + width > vt.cols then begin
    if vt.autowrap then begin
      vt.cx <- 0;
      vt_newline vt
    end
    else vt.cx <- max 0 (vt.cols - width)
  end;
  if vt.insert_mode then
    for x = vt.cols - 1 downto vt.cx + width do
      vt.grid.(vt.cy).(x) <- vt.grid.(vt.cy).(x - width)
    done;
  vt.grid.(vt.cy).(vt.cx) <- (text, vt.sgr);
  for i = 1 to width - 1 do
    if vt.cx + i < vt.cols then vt.grid.(vt.cy).(vt.cx + i) <- ("", vt.sgr)
  done;
  if vt.cx + width >= vt.cols then begin
    (* DECAWM: the cursor stays on the last cell until the next
       printable character, so a full-width line followed by
       CRLF does not gain a blank line *)
    vt.cx <- vt.cols - 1;
    if vt.autowrap then vt.wrap_pending <- true
  end
  else vt.cx <- vt.cx + width

let vt_erase_line vt from to_ =
  for x = max 0 from to min (vt.cols - 1) to_ do
    vt.grid.(vt.cy).(x) <- (" ", "")
  done

let vt_set_mode vt mode enabled =
  match mode with
  | 1 -> vt.app_cursor <- enabled
  | 6 ->
      vt.origin_mode <- enabled;
      vt.cx <- 0;
      vt.cy <- (if enabled then vt.scroll_top else 0)
  | 7 -> vt.autowrap <- enabled
  | 25 -> vt.cursor_visible <- enabled
  | 47 | 1047 ->
      if enabled then vt_enter_alt vt ~clear:(mode = 1047)
      else vt_exit_alt vt
  | 1048 -> if enabled then vt_save_cursor vt else vt_restore_cursor vt
  | 1049 ->
      if enabled then begin
        vt_save_cursor vt;
        vt_enter_alt vt ~clear:true
      end
      else begin
        vt_exit_alt vt;
        vt_restore_cursor vt
      end
  | 1000 | 1002 | 1003 ->
      vt.mouse_mode <- (if enabled then mode else 0)
  | 1006 -> vt.mouse_sgr <- enabled
  | 1007 -> vt.alt_scroll <- enabled
  | 2004 -> vt.bracketed_paste <- enabled
  | _ -> ()

let vt_csi vt params final =
  let private_ = String.length params > 0 && params.[0] = '?' in
  let secondary = String.length params > 0 && params.[0] = '>' in
  let intermediate =
    String.exists
      (fun c -> c >= ' ' && c <= '/')
      params
  in
  let nums =
    let body =
      if private_ || secondary then
        String.sub params 1 (String.length params - 1)
      else params
    in
    if body = "" then []
    else
      String.split_on_char ';' body
      |> List.map (fun part ->
             let digits =
               String.concat ""
                 (List.filter_map
                    (fun c ->
                      if c >= '0' && c <= '9' then Some (String.make 1 c)
                      else None)
                    (List.init (String.length part) (String.get part)))
             in
             if digits = "" then 0 else int_of_string digits)
  in
  let arg index default =
    match List.nth_opt nums index with
    | Some n when n > 0 -> n
    | _ -> default
  in
  let arg0 index = Option.value (List.nth_opt nums index) ~default:0 in
  (* queries and mode sets first: a private/intermediate prefix
     must never fall through to SGR or cursor handling *)
  if private_ && (final = 'h' || final = 'l') then
    List.iter (fun mode -> vt_set_mode vt mode (final = 'h')) nums
  else if (not private_) && (not secondary) && final = 'h' then
    List.iter (fun mode -> if mode = 4 then vt.insert_mode <- true) nums
  else if (not private_) && (not secondary) && final = 'l' then
    List.iter (fun mode -> if mode = 4 then vt.insert_mode <- false) nums
  else if final = 'c' && not intermediate then
    (* DA / secondary DA: full-screen programs wait for this *)
    vt.responses <-
      vt.responses
      @ [ (if secondary then "\027[>0;276;0c" else "\027[?62;22c") ]
  else if final = 'n' && not private_ && not secondary then
    vt.responses <-
      vt.responses
      @ [
          (match arg0 0 with
           | 6 -> Printf.sprintf "\027[%d;%dR" (vt.cy + 1) (vt.cx + 1)
           | _ -> "\027[0n");
        ]
  else if final = 't' && not private_ && List.length nums <= 1 then
    (* XTWINOPS text-area size report *)
    (match arg0 0 with
     | 18 ->
         vt.responses <-
           vt.responses
           @ [ Printf.sprintf "\027[8;%d;%dt" vt.rows vt.cols ]
     | 19 ->
         vt.responses <-
           vt.responses
           @ [ Printf.sprintf "\027[9;%d;%dt" vt.rows vt.cols ]
     | _ -> ())
  else if private_ || secondary || intermediate then
    (* DECRQM, kitty keyboard, DECSCUSR and friends: consumed *)
    ()
  else begin
    (match final with
     | 'A' | 'B' | 'C' | 'D' | 'E' | 'F' | 'G' | '`' | 'H' | 'f' | 'd'
     | 'a' | 'e' ->
         vt.wrap_pending <- false
     | _ -> ());
    match final with
    | 'A' -> vt.cy <- max (if vt.origin_mode then vt.scroll_top else 0) (vt.cy - arg 0 1)
    | 'B' | 'e' ->
        vt.cy <- min (if vt.origin_mode then vt.scroll_bottom else vt.rows - 1) (vt.cy + arg 0 1)
    | 'C' | 'a' -> vt.cx <- min (vt.cols - 1) (vt.cx + arg 0 1)
    | 'D' -> vt.cx <- max 0 (vt.cx - arg 0 1)
    | 'E' ->
        vt.cy <- min (vt.rows - 1) (vt.cy + arg 0 1);
        vt.cx <- 0
    | 'F' ->
        vt.cy <- max 0 (vt.cy - arg 0 1);
        vt.cx <- 0
    | 'G' | '`' -> vt.cx <- min (vt.cols - 1) (arg 0 1 - 1)
    | 'H' | 'f' ->
        let top = if vt.origin_mode then vt.scroll_top else 0 in
        let bottom = if vt.origin_mode then vt.scroll_bottom else vt.rows - 1 in
        vt.cy <- min bottom (top + arg 0 1 - 1);
        vt.cx <- min (vt.cols - 1) (arg 1 1 - 1)
    | 'd' -> vt.cy <- min (vt.rows - 1) (arg 0 1 - 1)
    | 'J' -> (
        match arg0 0 with
        | 0 ->
            vt_erase_line vt vt.cx (vt.cols - 1);
            for y = vt.cy + 1 to vt.rows - 1 do
              vt.grid.(y) <- vt_blank_row vt
            done
        | 1 ->
            vt_erase_line vt 0 vt.cx;
            for y = 0 to vt.cy - 1 do
              vt.grid.(y) <- vt_blank_row vt
            done
        | 2 ->
            for y = 0 to vt.rows - 1 do
              vt.grid.(y) <- vt_blank_row vt
            done
        | _ ->
            (* ED 3 also drops scrollback; ED 2 must not *)
            for y = 0 to vt.rows - 1 do
              vt.grid.(y) <- vt_blank_row vt
            done;
            vt.scrollback <- [];
            vt.view_offset <- 0)
    | 'K' -> (
        match arg0 0 with
        | 0 -> vt_erase_line vt vt.cx (vt.cols - 1)
        | 1 -> vt_erase_line vt 0 vt.cx
        | _ -> vt_erase_line vt 0 (vt.cols - 1))
    | 'L' ->
        if vt.cy >= vt.scroll_top && vt.cy <= vt.scroll_bottom then
          for _ = 1 to min (arg 0 1) (vt.scroll_bottom - vt.cy + 1) do
            for y = vt.scroll_bottom downto vt.cy + 1 do
              vt.grid.(y) <- vt.grid.(y - 1)
            done;
            vt.grid.(vt.cy) <- vt_blank_row vt
          done
    | 'M' ->
        if vt.cy >= vt.scroll_top && vt.cy <= vt.scroll_bottom then
          for _ = 1 to min (arg 0 1) (vt.scroll_bottom - vt.cy + 1) do
            for y = vt.cy to vt.scroll_bottom - 1 do
              vt.grid.(y) <- vt.grid.(y + 1)
            done;
            vt.grid.(vt.scroll_bottom) <- vt_blank_row vt
          done
    | 'P' ->
        let n = arg 0 1 in
        for x = vt.cx to vt.cols - 1 do
          vt.grid.(vt.cy).(x) <-
            (if x + n < vt.cols then vt.grid.(vt.cy).(x + n) else (" ", ""))
        done
    | '@' ->
        let n = arg 0 1 in
        for x = vt.cols - 1 downto vt.cx do
          vt.grid.(vt.cy).(x) <-
            (if x - n >= vt.cx then vt.grid.(vt.cy).(x - n) else (" ", ""))
        done
    | 'X' -> vt_erase_line vt vt.cx (vt.cx + arg 0 1 - 1)
    | 'S' ->
        for _ = 1 to arg 0 1 do
          vt_scroll_up vt
        done
    | 'T' ->
        if List.length nums <= 1 then
          for _ = 1 to arg 0 1 do
            vt_scroll_down vt
          done
    | 'r' ->
        let top = arg 0 1 - 1 in
        let bottom = arg 1 vt.rows - 1 in
        if top < bottom && bottom < vt.rows then begin
          vt.scroll_top <- top;
          vt.scroll_bottom <- bottom
        end
        else begin
          vt.scroll_top <- 0;
          vt.scroll_bottom <- vt.rows - 1
        end;
        vt.cx <- 0;
        vt.cy <- (if vt.origin_mode then vt.scroll_top else 0);
        vt.wrap_pending <- false
    | 'm' ->
        (* SGR: 0/empty resets, otherwise accumulate parameters *)
        if params = "" || params = "0" then vt.sgr <- ""
        else if vt.sgr = "" then vt.sgr <- params
        else vt.sgr <- vt.sgr ^ ";" ^ params
    | 's' -> vt_save_cursor vt
    | 'u' -> vt_restore_cursor vt
    | _ -> ()
  end

let utf8_length first =
  let code = Char.code first in
  if code < 0x80 then 1
  else if code >= 0xF0 then 4
  else if code >= 0xE0 then 3
  else if code >= 0xC0 then 2
  else 1


(* OSC color spec: #rgb/#rrggbb/#rrrgggbbb, rgb:r/g/b with
   1-4 hex digits per channel *)
let vt_parse_color spec =
  let scale value digits =
    let max = (1 lsl (4 * digits)) - 1 in
    value * 255 / max
  in
  let hex text =
    try Some (int_of_string ("0x" ^ text)) with _ -> None
  in
  if String.length spec > 1 && spec.[0] = '#' then
    let body = String.sub spec 1 (String.length spec - 1) in
    let n = String.length body in
    if n mod 3 = 0 && n >= 3 && n <= 12 then
      let digits = n / 3 in
      match
        ( hex (String.sub body 0 digits),
          hex (String.sub body digits digits),
          hex (String.sub body (2 * digits) digits) )
      with
      | Some r, Some g, Some b ->
          Some
            (Tui_theme.rgb (scale r digits) (scale g digits)
               (scale b digits))
      | _ -> None
    else None
  else if
    String.length spec > 4 && String.sub spec 0 4 = "rgb:"
  then
    match
      String.split_on_char '/'
        (String.sub spec 4 (String.length spec - 4))
    with
    | [ rs; gs; bs ] -> (
        match (hex rs, hex gs, hex bs) with
        | Some r, Some g, Some b ->
            Some
              (Tui_theme.rgb (scale r (String.length rs))
                 (scale g (String.length gs))
                 (scale b (String.length bs)))
        | _ -> None)
    | _ -> None
  else None

let vt_color_reply code index (color : Tui_theme.color) =
  Printf.sprintf "\027]%d;%srgb:%02x%02x/%02x%02x/%02x%02x\027\\" code
    (match index with Some i -> string_of_int i ^ ";" | None -> "")
    (Tui_theme.clamp_channel color.r) (Tui_theme.clamp_channel color.r)
    (Tui_theme.clamp_channel color.g) (Tui_theme.clamp_channel color.g)
    (Tui_theme.clamp_channel color.b) (Tui_theme.clamp_channel color.b)

(* OSC 0/2 title; OSC 4 palette set/query (pairs), OSC 10/11
   foreground/background set/query, OSC 104/110/111 reset *)
let vt_osc vt body =
  match String.split_on_char ';' body with
  | ("0" | "2") :: rest ->
      let title = String.concat ";" rest in
      vt.title <- (if title = "" then None else Some title)
  | "4" :: rest ->
      let palette =
        match vt.palette with
        | Some palette -> palette
        | None ->
            let palette = Array.make 16 (Tui_theme.rgb 0 0 0) in
            vt.palette <- Some palette;
            palette
      in
      let rec pairs = function
        | index :: spec :: rest -> (
            (match int_of_string_opt index with
             | Some index when index >= 0 && index < 16 ->
                 if spec = "?" then
                   vt.responses <-
                     vt.responses
                     @ [ vt_color_reply 4 (Some index) palette.(index) ]
                 else
                   (match vt_parse_color spec with
                    | Some color -> palette.(index) <- color
                    | None -> ())
             | _ -> ());
            pairs rest)
        | _ -> ()
      in
      pairs rest
  | ("10" | "11") as code :: spec :: _ ->
      let is_fg = code = "10" in
      if spec = "?" then
        match if is_fg then vt.palette_fg else vt.palette_bg with
        | Some color ->
            vt.responses <-
              vt.responses
              @ [ vt_color_reply (int_of_string code) None color ]
        | None -> ()
      else
        (match vt_parse_color spec with
         | Some color ->
             if is_fg then vt.palette_fg <- Some color
             else vt.palette_bg <- Some color
         | None -> ())
  | [ "104" ] -> vt.palette <- None
  | "104" :: rest ->
      (match vt.palette with
       | Some palette ->
           List.iter
             (fun index ->
               match int_of_string_opt index with
               | Some index when index >= 0 && index < 16 ->
                   palette.(index) <- Tui_theme.rgb 0 0 0
               | _ -> ())
             rest
       | None -> ())
  | [ "110" ] -> vt.palette_fg <- None
  | [ "111" ] -> vt.palette_bg <- None
  | _ -> ()

(* Write the theme palette into the embedded terminal
   (applyTerminalTheme): OSC bytes feed the VT, not the pty *)
let vt_apply_theme_palette vt theme =
  let palette, fg, bg = Tui_theme.terminal_palette theme in
  vt.palette <- Some (Array.of_list palette);
  vt.palette_fg <- Some fg;
  vt.palette_bg <- Some bg

let vt_palette vt =
  match (vt.palette, vt.palette_fg, vt.palette_bg) with
  | Some palette, Some fg, Some bg -> Some (Array.to_list palette, fg, bg)
  | _ -> None

let vt_drain_responses vt =
  let responses = vt.responses in
  vt.responses <- [];
  String.concat "" responses

let vt_feed vt input =
  vt.scrolled <- 0;
  let text = vt.pending ^ input in
  vt.pending <- "";
  let n = String.length text in
  let i = ref 0 in
  while !i < n do
    let c = text.[!i] in
    if c = '\027' then begin
      if !i + 1 >= n then begin
        vt.pending <- String.sub text !i (n - !i);
        i := n
      end
      else
        match text.[!i + 1] with
        | '[' ->
            let j = ref (!i + 2) in
            while
              !j < n
              && not (text.[!j] >= '@' && text.[!j] <= '~')
            do
              incr j
            done;
            if !j >= n then begin
              vt.pending <- String.sub text !i (n - !i);
              i := n
            end
            else begin
              vt_csi vt
                (String.sub text (!i + 2) (!j - !i - 2))
                text.[!j];
              i := !j + 1
            end
        | ']' | 'P' | 'X' | '^' | '_' ->
            (* string sequences end at BEL or ST *)
            let j = ref (!i + 2) in
            let stop = ref None in
            while !j < n && !stop = None do
              if text.[!j] = '\007' then stop := Some (!j, !j + 1)
              else if text.[!j] = '\027' && !j + 1 < n && text.[!j + 1] = '\\'
              then stop := Some (!j, !j + 2)
              else incr j
            done;
            (match !stop with
             | Some (body_end, next) ->
                 if text.[!i + 1] = ']' then begin
                   let body =
                     String.sub text (!i + 2)
                       (max 0 (body_end - !i - 2))
                   in
                   vt_osc vt body
                 end;
                 i := next
             | None ->
                 vt.pending <- String.sub text !i (n - !i);
                 i := n)
        | '(' | ')' | '*' | '+' | '-' | '.' | '/' | '#' ->
            if !i + 2 >= n then begin
              vt.pending <- String.sub text !i (n - !i);
              i := n
            end
            else i := !i + 3
        | 'c' ->
            for y = 0 to vt.rows - 1 do
              vt.grid.(y) <- Array.make vt.cols (" ", "")
            done;
            vt.cx <- 0;
            vt.cy <- 0;
            vt.scrollback <- [];
            vt.view_offset <- 0;
            vt.alt_grid <- None;
            vt.saved_cursor <- None;
            vt.scroll_top <- 0;
            vt.scroll_bottom <- vt.rows - 1;
            vt.wrap_pending <- false;
            vt.autowrap <- true;
            vt.insert_mode <- false;
            vt.origin_mode <- false;
            vt.app_cursor <- false;
            vt.bracketed_paste <- false;
            vt.mouse_mode <- 0;
            vt.mouse_sgr <- false;
            vt.cursor_visible <- true;
            vt.title <- None;
            vt.sgr <- "";
            vt.palette <- None;
            vt.palette_fg <- None;
            vt.palette_bg <- None;
            i := !i + 2
        | '7' ->
            vt_save_cursor vt;
            i := !i + 2
        | '8' ->
            vt_restore_cursor vt;
            i := !i + 2
        | 'D' ->
            vt_newline vt;
            i := !i + 2
        | 'E' ->
            vt.cx <- 0;
            vt_newline vt;
            i := !i + 2
        | 'M' ->
            vt_reverse_index vt;
            i := !i + 2
        | _ -> i := !i + 2
    end
    else if c = '\r' then begin
      vt.cx <- 0;
      vt.wrap_pending <- false;
      incr i
    end
    else if c = '\n' || c = '\011' || c = '\012' then begin
      vt_newline vt;
      incr i
    end
    else if c = '\008' then begin
      vt.cx <- max 0 (vt.cx - 1);
      vt.wrap_pending <- false;
      incr i
    end
    else if c = '\t' then begin
      vt.cx <- min (vt.cols - 1) (((vt.cx / 8) + 1) * 8);
      vt.wrap_pending <- false;
      incr i
    end
    else if Char.code c < 0x20 || c = '\127' then incr i
    else begin
      let length = utf8_length c in
      if !i + length > n then begin
        vt.pending <- String.sub text !i (n - !i);
        i := n
      end
      else begin
        vt_put vt (String.sub text !i length);
        i := !i + length
      end
    end
  done;
  if vt.view_offset > 0 then
    vt.view_offset <-
      min (List.length vt.scrollback) (vt.view_offset + vt.scrolled)

(* Rows the pane shows: the live grid, or a window ending
   [view_offset] rows above its bottom (wheel scrollback;
   output landing keeps a scrolled-back view on its rows). *)
let vt_view_rows vt =
  let all = vt.scrollback @ Array.to_list vt.grid in
  let total = List.length all in
  let offset = min vt.view_offset (max 0 (total - vt.rows)) in
  List.filteri
    (fun i _ -> i >= total - offset - vt.rows && i < total - offset)
    all

let vt_scroll_view vt delta =
  vt.view_offset <-
    max 0
      (min (List.length vt.scrollback) (vt.view_offset + delta))

let vt_scroll_to_bottom vt = vt.view_offset <- 0

let vt_lines vt =
  vt_view_rows vt
  |> List.map (fun row ->
         let line =
           String.concat "" (Array.to_list (Array.map fst row))
         in
         let rec trim_end i =
           if i > 0 && line.[i - 1] = ' ' then trim_end (i - 1) else i
         in
         String.sub line 0 (trim_end (String.length line)))

let vt_title vt = vt.title

(* Styled lines: SGR runs re-emitted as ANSI, reset at line end
   when a run is open. Plain text equals vt_lines. *)
let vt_styled_lines vt =
  vt_view_rows vt
  |> List.map (fun row ->
         let buf = Buffer.create 128 in
         let current = ref "" in
         Array.iter
           (fun (text, sgr) ->
             if sgr <> !current then begin
               Buffer.add_string buf
                 (if sgr = "" then "\027[0m"
                  else "\027[0;" ^ sgr ^ "m");
               current := sgr
             end;
             Buffer.add_string buf text)
           row;
         if !current <> "" then Buffer.add_string buf "\027[0m";
         let line = Buffer.contents buf in
         let plain = String.concat "" (Array.to_list (Array.map fst row)) in
         let rec trim_end i =
           if i > 0 && plain.[i - 1] = ' ' then trim_end (i - 1) else i
         in
         if trim_end (String.length plain) = 0 then "" else line)

(* SGR parameters recolored through the theme terminal palette
   (terminalPalette OSC 4/10/11): ANSI 0-15 become truecolor,
   default fg/bg become the palette foreground/background, other
   attributes and 256/truecolor sequences pass through. *)
let sgr_through_palette palette fg bg sgr =
  let colors = Array.of_list palette in
  let truecolor prefix (c : Tui_theme.color) =
    Printf.sprintf "%s;2;%d;%d;%d" prefix (Tui_theme.clamp_channel c.r)
      (Tui_theme.clamp_channel c.g) (Tui_theme.clamp_channel c.b)
  in
  let params =
    if sgr = "" then []
    else
      String.split_on_char ';' sgr
      |> List.map (fun group ->
             String.split_on_char ':' group
             |> List.map (fun part ->
                    if part = "" then None else int_of_string_opt part))
  in
  let flat group = List.filter_map (fun x -> x) group in
  let rec go acc = function
    | [] -> List.rev acc
    (* semicolon colour form spans groups: 38;5;n / 38;2;r;g;b *)
    | [ Some ((38 | 48) as prefix) ] :: [ Some 5 ] :: [ Some n ] :: rest when n < 16 ->
        go (truecolor (string_of_int prefix) colors.(n) :: acc) rest
    | [ Some ((38 | 48) as prefix) ] :: [ Some 5 ] :: [ Some n ] :: rest ->
        go (Printf.sprintf "%d;5;%d" prefix n :: acc) rest
    | [ Some ((38 | 48) as prefix) ] :: [ Some 2 ] :: [ Some r ] :: [ Some g ] :: [ Some b ] :: rest ->
        go
          (Printf.sprintf "%d;2;%d;%d;%d" prefix
             (Tui_theme.clamp_channel r) (Tui_theme.clamp_channel g)
             (Tui_theme.clamp_channel b)
          :: acc)
          rest
    | group :: rest -> (
        match flat group with
        | [ n ] when n >= 30 && n <= 37 ->
            go (truecolor "38" colors.(n - 30) :: acc) rest
        | [ n ] when n >= 90 && n <= 97 ->
            go (truecolor "38" colors.(n - 90 + 8) :: acc) rest
        | [ n ] when n >= 40 && n <= 47 ->
            go (truecolor "48" colors.(n - 40) :: acc) rest
        | [ n ] when n >= 100 && n <= 107 ->
            go (truecolor "48" colors.(n - 100 + 8) :: acc) rest
        | ((38 | 48) as prefix) :: 5 :: n :: _ when n < 16 ->
            go (truecolor (string_of_int prefix) colors.(n) :: acc) rest
        | ((38 | 48) as prefix) :: 5 :: n :: _ ->
            go (Printf.sprintf "%d;5;%d" prefix n :: acc) rest
        | ((38 | 48) as prefix) :: 2 :: tail ->
            (* colon form may carry a colour-space id before rgb *)
            let rgb =
              match tail with
              | [ r; g; b ] -> Some (r, g, b)
              | _ :: [ r; g; b ] -> Some (r, g, b)
              | _ -> None
            in
            (match rgb with
             | Some (r, g, b) ->
                 go
                   (Printf.sprintf "%d;2;%d;%d;%d" prefix
                      (Tui_theme.clamp_channel r)
                      (Tui_theme.clamp_channel g)
                      (Tui_theme.clamp_channel b)
                   :: acc)
                   rest
             | None -> go acc rest)
        | [ 39 ] -> go (truecolor "38" fg :: acc) rest
        | [ 49 ] -> go (truecolor "48" bg :: acc) rest
        | _ ->
            (* other attributes keep their colon subparameters *)
            let text =
              String.concat ":"
                (List.map
                   (function None -> "" | Some n -> string_of_int n)
                   group)
            in
            go (text :: acc) rest)
  in
  String.concat ";" (go [] params)

let vt_styled_lines_palette palette fg bg vt =
  vt_view_rows vt
  |> List.map (fun row ->
         let buf = Buffer.create 128 in
         let current = ref "" in
         Array.iter
           (fun (text, sgr) ->
             if sgr <> !current then begin
               Buffer.add_string buf
                 (if sgr = "" then "\027[0m"
                  else
                    "\027[0;" ^ sgr_through_palette palette fg bg sgr
                    ^ "m");
               current := sgr
             end;
             Buffer.add_string buf text)
           row;
         if !current <> "" then Buffer.add_string buf "\027[0m";
         let line = Buffer.contents buf in
         let plain = String.concat "" (Array.to_list (Array.map fst row)) in
         let rec trim_end i =
           if i > 0 && plain.[i - 1] = ' ' then trim_end (i - 1) else i
         in
         if trim_end (String.length plain) = 0 then "" else line)

let vt_cursor vt = (vt.cx, vt.cy)

let vt_cursor_visible vt = vt.cursor_visible && vt.view_offset = 0

let vt_app_cursor vt = vt.app_cursor

let vt_bracketed_paste vt = vt.bracketed_paste

let vt_mouse_mode vt = vt.mouse_mode

let vt_alt_screen vt = vt.alt_grid <> None

let vt_alt_scroll vt = vt.alt_scroll

(* Key press -> bytes for the pty (EmbeddedTerminalRenderable
   handleKeyPress): text as-is, enter CR, ctrl letters control
   codes, alt/meta ESC prefix, arrows CSI, shift+tab CSI Z. *)
let key_to_bytes ?(app_cursor = false) (event : Notty.Unescape.event) =
  let has mods m = List.mem m mods in
  let modifier mods =
    1
    + (if has mods `Shift then 1 else 0)
    + (if has mods `Meta then 2 else 0)
    + (if has mods `Ctrl then 4 else 0)
  in
  let cursor_key final mods =
    if modifier mods = 1 then
      if app_cursor then "\027O" ^ final else "\027[" ^ final
    else Printf.sprintf "\027[1;%d%s" (modifier mods) final
  in
  let tilde code mods =
    if modifier mods = 1 then Printf.sprintf "\027[%d~" code
    else Printf.sprintf "\027[%d;%d~" code (modifier mods)
  in
  match event with
  | `Key (`ASCII c, mods) ->
      if has mods `Ctrl then
        let code = Char.code (Char.uppercase_ascii c) - 64 in
        if code >= 0 && code < 32 then
          (if has mods `Meta then "\027" else "")
          ^ String.make 1 (Char.chr code)
        else ""
      else if has mods `Meta then "\027" ^ String.make 1 c
      else String.make 1 c
  | `Key (`Uchar u, mods) ->
      let buf = Buffer.create 4 in
      Buffer.add_utf_8_uchar buf u;
      let text = Buffer.contents buf in
      if has mods `Meta then "\027" ^ text else text
  | `Key (`Enter, mods) -> if has mods `Meta then "\027\r" else "\r"
  | `Key (`Escape, _) -> "\027"
  | `Key (`Tab, mods) ->
      if has mods `Shift then "\027[Z"
      else if has mods `Meta then "\027\t"
      else "\t"
  | `Key (`Backspace, mods) ->
      if has mods `Meta then "\027\127" else "\127"
  | `Key (`Arrow `Up, mods) -> cursor_key "A" mods
  | `Key (`Arrow `Down, mods) -> cursor_key "B" mods
  | `Key (`Arrow `Right, mods) -> cursor_key "C" mods
  | `Key (`Arrow `Left, mods) -> cursor_key "D" mods
  | `Key (`Home, mods) -> cursor_key "H" mods
  | `Key (`End, mods) -> cursor_key "F" mods
  | `Key (`Page `Up, mods) -> tilde 5 mods
  | `Key (`Page `Down, mods) -> tilde 6 mods
  | `Key (`Insert, mods) -> tilde 2 mods
  | `Key (`Delete, mods) -> tilde 3 mods
  | `Key (`Function n, mods) ->
      if n >= 1 && n <= 4 then
        if modifier mods = 1 then
          "\027O" ^ String.make 1 (Char.chr (Char.code 'P' + n - 1))
        else
          Printf.sprintf "\027[1;%d%s" (modifier mods)
            (String.make 1 (Char.chr (Char.code 'P' + n - 1)))
      else
        let code =
          match n with
          | 5 -> 15 | 6 -> 17 | 7 -> 18 | 8 -> 19 | 9 -> 20 | 10 -> 21
          | 11 -> 23 | 12 -> 24 | _ -> 0
        in
        if code = 0 then "" else tilde code mods
  | _ -> ""

let vt_key_to_bytes vt event = key_to_bytes ~app_cursor:vt.app_cursor event

(* Mouse reporting for a child that enabled it (?1000/1002/1003,
   SGR ?1006): [col]/[row] are 1-based pane-local cells. *)
let vt_mouse_bytes vt kind ~col ~row ~mods =
  if vt.mouse_mode = 0 then ""
  else
    let has m = List.mem m mods in
    let mod_bits =
      (if has `Shift then 4 else 0)
      + (if has `Meta then 8 else 0)
      + (if has `Ctrl then 16 else 0)
    in
    let col = max 1 col and row = max 1 row in
    let encode button release =
      if vt.mouse_sgr then
        Printf.sprintf "\027[<%d;%d;%d%s" (button + mod_bits) col row
          (if release then "m" else "M")
      else
        let byte n = String.make 1 (Char.chr (min 255 (n + 32))) in
        "\027[M"
        ^ byte ((if release then 3 else button) + mod_bits)
        ^ byte col ^ byte row
    in
    match kind with
    | `Press `Left -> encode 0 false
    | `Press `Middle -> encode 1 false
    | `Press `Right -> encode 2 false
    | `Press (`Scroll `Up) -> encode 64 false
    | `Press (`Scroll `Down) -> encode 65 false
    | `Release -> encode 0 true
    | `Drag -> if vt.mouse_mode >= 1002 then encode 32 false else ""
    | _ -> ""

(* ---------- JS TUI plugin lifecycle (plugin/context.tsx) ----------
   activate: deactivate first, clear contributions, setup, on
   failure clear contributions and record setup failure; success
   marks active. deactivate: inactive first, run cleanups, clear
   contributions, status inactive. Serialized by caller queue. *)
type tui_plugin_registration = {
  plugin_id : string;
  plugin_active : bool;
  plugin_routes : string list;
  plugin_slots : string list;
  plugin_cleanups : int;
  plugin_setup_error : string option;
}

let tui_plugin_register id =
  {
    plugin_id = id;
    plugin_active = false;
    plugin_routes = [];
    plugin_slots = [];
    plugin_cleanups = 0;
    plugin_setup_error = None;
  }

let tui_plugin_clear_contributions reg =
  { reg with plugin_routes = []; plugin_slots = [] }

let tui_plugin_activate reg ~setup =
  let reg =
    tui_plugin_clear_contributions
      { reg with plugin_active = false; plugin_cleanups = 0 }
  in
  match setup () with
  | Ok (routes, slots, cleanups) ->
      ( {
          reg with
          plugin_active = true;
          plugin_routes = routes;
          plugin_slots = slots;
          plugin_cleanups = cleanups;
          plugin_setup_error = None;
        },
        true )
  | Error message ->
      ( {
          (tui_plugin_clear_contributions reg) with
          plugin_setup_error = Some message;
        },
        false )

let tui_plugin_deactivate reg ~cleanup =
  if not reg.plugin_active then (reg, false)
  else
    let reg = { reg with plugin_active = false; plugin_cleanups = 0 } in
    let result = cleanup () in
    ( tui_plugin_clear_contributions reg,
      match result with Ok () -> true | Error _ -> true )
