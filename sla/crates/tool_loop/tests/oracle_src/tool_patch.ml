(* Narrow face of lib/tool_patch.ml: registry constants and the
   grammar verbatim; parse/apply covers Add/Delete/Update (with
   Move) over the scripted file set shared with the edit face,
   with the real boundary/invalid-hunk/empty refusals and the
   external-then-single-edit authorization shape. *)

let name = "patch"

let id = "opencode.tool.patch"

let permission_action = "edit"

let codemode_description =
  "Apply multi-file edits inside `*** Begin Patch` ... `*** End Patch`. \
   Start each operation with `*** Add File: <path>` (every content line \
   prefixed with `+`), `*** Delete File: <path>`, or `*** Update File: \
   <path>` (optional `*** Move to: <path>`, then `@@ [context]` hunks \
   with space/`-`/`+` line prefixes)."

let description =
  "Use the `patch` tool to edit files. Your patch language is a \
   stripped\xe2\x80\x91down, file\xe2\x80\x91oriented diff format designed to be easy to parse \
   and safe to apply. You can think of it as a high\xe2\x80\x91level envelope:\n\n\
   *** Begin Patch\n\
   [ one or more file sections ]\n\
   *** End Patch\n\n\
   Within that envelope, you get a sequence of file operations.\n\
   You MUST include a header to specify the action you are taking.\n\
   Each operation starts with one of three headers:\n\n\
   *** Add File: <path> - create a new file. Every following line is a + \
   line (the initial contents).\n\
   *** Delete File: <path> - remove an existing file. Nothing follows.\n\
   *** Update File: <path> - patch an existing file in place (optionally \
   with a rename).\n\n\
   Example patch:\n\n\
   ```\n\
   *** Begin Patch\n\
   *** Add File: hello.txt\n\
   +Hello world\n\
   *** Update File: src/app.py\n\
   *** Move to: src/main.py\n\
   @@ def greet():\n\
   -print(\"Hi\")\n\
   +print(\"Hello, world!\")\n\
   *** Delete File: obsolete.txt\n\
   *** End Patch\n\
   ```\n\n\
   It is important to remember:\n\n\
   - You must include a header with your intended action (Add/Delete/Update)\n\
   - You must prefix new lines with `+` even when creating a new file\n"

let grammar =
  "start: begin_patch hunk+ end_patch\n\
   begin_patch: \"*** Begin Patch\" LF\n\
   end_patch: \"*** End Patch\" LF?\n\n\
   hunk: add_hunk | delete_hunk | update_hunk\n\
   add_hunk: \"*** Add File: \" filename LF add_line+\n\
   delete_hunk: \"*** Delete File: \" filename LF\n\
   update_hunk: \"*** Update File: \" filename LF change_move? change?\n\n\
   filename: /(.+)/\n\
   add_line: \"+\" /(.*)/ LF -> line\n\n\
   change_move: \"*** Move to: \" filename LF\n\
   change: (change_context | change_line)+ eof_line?\n\
   change_context: (\"@@\" | \"@@ \" /(.+)/) LF\n\
   change_line: (\"+\" | \"-\" | \" \") /(.*)/ LF\n"

type input = { patch_text : string }

type result = { output : string; files : Tool_edit.file_diff list }

type hunk =
  | Add of { path : string; contents : string }
  | Delete of { path : string }
  | Update of {
      path : string;
      move_path : string option;
      chunks : (string list * string list) list;
    }

let starts_with s prefix =
  String.length s >= String.length prefix
  && String.sub s 0 (String.length prefix) = prefix

let boundary_error boundary =
  Printf.sprintf "The %s line of the patch must be '%s'" boundary
    (if boundary = "first" then "*** Begin Patch" else "*** End Patch")

let invalid_hunk line line_number =
  Printf.sprintf
    "Invalid hunk at line %d: '%s' is not a valid hunk header. Valid \
     hunk headers: '*** Add File: {path}', '*** Delete File: {path}', \
     '*** Update File: {path}'"
    line_number line

let is_boundary line =
  line = "*** End Patch"
  || starts_with line "*** Add File: "
  || starts_with line "*** Delete File: "
  || starts_with line "*** Update File: "

let parse text =
  let lines = String.split_on_char '\n' text in
  let lines =
    match List.rev lines with "" :: rest -> List.rev rest | _ -> lines
  in
  match lines with
  | [] -> Error (boundary_error "first")
  | first :: _ when first <> "*** Begin Patch" ->
      Error (boundary_error "first")
  | _ -> (
      match List.rev lines with
      | last :: _ when last <> "*** End Patch" -> Error (boundary_error "last")
      | _ ->
          let body = List.filteri (fun i _ -> i > 0) lines in
          let body =
            List.filteri (fun i _ -> i < List.length body - 1) body
          in
          let rec go hunks index = function
            | [] -> Ok (List.rev hunks)
            | line :: rest when starts_with line "*** Add File: " ->
                let path = String.sub line 14 (String.length line - 14) in
                let rec collect acc = function
                  | l :: ls when starts_with l "+" ->
                      collect
                        (String.sub l 1 (String.length l - 1) :: acc)
                        ls
                  | ls -> (List.rev acc, ls)
                in
                let contents, rest = collect [] rest in
                let consumed = List.length contents in
                go
                  (Add
                     {
                       path;
                       contents =
                         String.concat ""
                           (List.map (fun l -> l ^ "\n") contents);
                     }
                  :: hunks)
                  (index + 1 + consumed) rest
            | line :: rest when starts_with line "*** Delete File: " ->
                let path = String.sub line 17 (String.length line - 17) in
                go (Delete { path } :: hunks) (index + 1) rest
            | line :: rest when starts_with line "*** Update File: " ->
                let path = String.sub line 17 (String.length line - 17) in
                let move_path, rest =
                  match rest with
                  | l :: ls when starts_with l "*** Move to: " ->
                      (Some (String.sub l 13 (String.length l - 13)), ls)
                  | _ -> (None, rest)
                in
                let rec collect_chunks chunks old_acc new_acc = function
                  | l :: ls when starts_with l "@@" ->
                      let chunks =
                        if old_acc = [] && new_acc = [] then chunks
                        else (List.rev old_acc, List.rev new_acc) :: chunks
                      in
                      collect_chunks chunks [] [] ls
                  | l :: ls when starts_with l " " ->
                      let text = String.sub l 1 (String.length l - 1) in
                      collect_chunks chunks (text :: old_acc)
                        (text :: new_acc) ls
                  | l :: ls when starts_with l "-" ->
                      collect_chunks chunks
                        (String.sub l 1 (String.length l - 1) :: old_acc)
                        new_acc ls
                  | l :: ls when starts_with l "+" ->
                      collect_chunks chunks old_acc
                        (String.sub l 1 (String.length l - 1) :: new_acc)
                        ls
                  | ls ->
                      let chunks =
                        if old_acc = [] && new_acc = [] then chunks
                        else (List.rev old_acc, List.rev new_acc) :: chunks
                      in
                      (List.rev chunks, ls)
                in
                let chunks, rest = collect_chunks [] [] [] rest in
                if chunks = [] then
                  Error
                    (Printf.sprintf "Update file hunk for path '%s' is empty"
                       path)
                else
                  go (Update { path; move_path; chunks } :: hunks)
                    (index + 1) rest
            | line :: _ -> Error (invalid_hunk line (index + 2))
          in
          go [] 0 body)

let hunk_path = function
  | Add { path; _ } -> path
  | Delete { path } -> path
  | Update { path; _ } -> path

let apply_chunks path source chunks =
  let lines = Tool_edit.lines_of source in
  let rec find_seq lines seq index =
    let rec starts_at i j =
      j >= List.length seq
      || (i + j < List.length lines
         && List.nth lines (i + j) = List.nth seq j
         && starts_at i (j + 1))
    in
    if index + List.length seq > List.length lines then None
    else if starts_at index 0 then Some index
    else find_seq lines seq (index + 1)
  in
  let rec go lines = function
    | [] -> Ok lines
    | (old_seq, new_seq) :: rest -> (
        match find_seq lines old_seq 0 with
        | None ->
            Error
              (Printf.sprintf "Failed to find expected lines in %s:\n%s" path
                 (String.concat "\n" old_seq))
        | Some at ->
            let before = List.filteri (fun i _ -> i < at) lines in
            let after =
              List.filteri (fun i _ -> i >= at + List.length old_seq) lines
            in
            go (before @ new_seq @ after) rest)
  in
  match go lines chunks with
  | Error _ as e -> e
  | Ok lines -> Ok (String.concat "" (List.map (fun l -> l ^ "\n") lines))

type prepared = {
  target : Tool_edit.target;
  move_target : Tool_edit.target option;
  before : string;
  after : string option;
  status : Tool_edit.status;
}

let execute ~cwd ~authorize ?(format_file = fun _ -> false) (input : input) =
  if input.patch_text = "" then Error "patchText is required"
  else
    match parse input.patch_text with
    | Error message -> Error ("patch verification failed: " ^ message)
    | Ok [] -> Error "patch rejected: empty patch"
    | Ok hunks -> (
        let prepare hunk =
          let target = Tool_edit.resolve_target ~cwd (hunk_path hunk) in
          let external_ok =
            match
              Tool_edit.external_request
                ~metadata:
                  [
                    ("filepath", target.Tool_edit.absolute);
                    ("parentDir", "/ext");
                  ]
                target
            with
            | None -> Ok ()
            | Some request ->
                if authorize request then Ok ()
                else Error ("Permission denied: " ^ request.action)
          in
          match external_ok with
          | Error _ as e -> e
          | Ok () -> (
              match hunk with
              | Add { contents; _ } ->
                  Ok
                    {
                      target;
                      move_target = None;
                      before = "";
                      after = Some contents;
                      status = Tool_edit.Added;
                    }
              | Delete { path } -> (
                  match List.assoc_opt path Tool_edit.scripted_files with
                  | None ->
                      Error
                        (Printf.sprintf
                           "patch verification failed: Failed to delete %s: \
                            file does not exist"
                           target.Tool_edit.resource)
                  | Some before ->
                      Ok
                        {
                          target;
                          move_target = None;
                          before;
                          after = None;
                          status = Tool_edit.Deleted;
                        })
              | Update { path; move_path; chunks } -> (
                  let move_target =
                    Option.map
                      (fun move -> Tool_edit.resolve_target ~cwd move)
                      move_path
                  in
                  match List.assoc_opt path Tool_edit.scripted_files with
                  | None ->
                      Error
                        (Printf.sprintf
                           "patch verification failed: Failed to read %s: \
                            file does not exist"
                           target.Tool_edit.resource)
                  | Some before -> (
                      match apply_chunks path before chunks with
                      | Error message ->
                          Error ("patch verification failed: " ^ message)
                      | Ok after ->
                          Ok
                            {
                              target;
                              move_target;
                              before;
                              after = Some after;
                              status = Tool_edit.Modified;
                            })))
        in
        let rec prepare_all acc = function
          | [] -> Ok (List.rev acc)
          | hunk :: rest -> (
              match prepare hunk with
              | Error _ as e -> e
              | Ok prepared -> prepare_all (prepared :: acc) rest)
        in
        match prepare_all [] hunks with
        | Error _ as e -> e
        | Ok prepared ->
            let patch_file p =
              let file =
                match p.move_target with
                | Some move -> move.Tool_edit.resource
                | None -> p.target.Tool_edit.resource
              in
              Tool_edit.file_diff ~status:p.status file p.before
                (Option.value p.after ~default:"")
            in
            let patch_files = List.map patch_file prepared in
            let targets =
              List.concat_map
                (fun p ->
                  p.target
                  ::
                  (match p.move_target with
                   | Some move -> [ move ]
                   | None -> []))
                prepared
            in
            let dedup list =
              List.fold_left
                (fun acc item ->
                  if List.mem item acc then acc else acc @ [ item ])
                [] list
            in
            let request : Tool_edit.permission_request =
              {
                action = "edit";
                resources =
                  dedup
                    (List.map (fun t -> t.Tool_edit.resource) targets);
                save = [ "*" ];
                files = Some patch_files;
                metadata = None;
              }
            in
            if not (authorize request) then
              Error ("Permission denied: " ^ request.action)
            else begin
              List.iter
                (fun p ->
                  match p.after with
                  | Some _ -> ignore (format_file p.target.Tool_edit.absolute)
                  | None -> ())
                prepared;
              Ok
                {
                  output =
                    String.concat "\n"
                      ("Success. Updated the following files:"
                      :: List.map
                           (fun (file : Tool_edit.file_diff) ->
                             (match file.status with
                              | Tool_edit.Added -> "A "
                              | Tool_edit.Deleted -> "D "
                              | Tool_edit.Modified -> "M ")
                             ^ file.file)
                           patch_files);
                  files = patch_files;
                }
            end)
