(* par446: composer/home parity vs opencode v2.6.6 (read as text
   only).

   - component/prompt/local-attachment.ts decodeFileURL reads
     new URL(value).pathname: WHATWG path normalization folds
     "." / ".." segments but keeps empty ones, so
     file:///a//b.png names /a//b.png and file:////a names //a.
   - prompt/directory-completion.ts directoryAutocomplete lists
     through file.list, which keeps only file/directory entries
     (a symlinked directory is a symlink entry, never offered by
     /cd) sorted by path localeCompare, not bytes.
   - component/prompt/autocomplete.tsx row: the description
     segment renders only when description is truthy, so an
     empty description adds no leading space (a whitespace-only
     one still does).
   - prompt/parse.ts parseSlashHead(text, /\s/): the separator is
     the full JS whitespace set and end is a UTF-16 index. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par446: " ^ name)

let () =
  let decode = Prompt_attach.decode_file_url in
  check "interior empty segment kept"
    (decode "file:///a//b.png" = Some "/a//b.png");
  check "leading empty segment kept"
    (decode "file:////a/b.png" = Some "//a/b.png");
  check "localhost empty segment kept"
    (decode "file://localhost//a.png" = Some "//a.png");
  check "trailing empty segments kept"
    (decode "file:///a/b//" = Some "/a/b//");
  check "dot after empty segment"
    (decode "file:///a//./b.png" = Some "/a//b.png");
  check "dotdot pops the empty segment"
    (decode "file:///a//../b.png" = Some "/a/b.png");
  check "plain dot still folds"
    (decode "file:///a/./b.png" = Some "/a/b.png");
  check "plain dotdot still folds"
    (decode "file:///a/../b.png" = Some "/b.png");
  check "root stays root" (decode "file:///" = Some "/");
  check "trailing dot keeps slash"
    (decode "file:///a/." = Some "/a/");
  check "trailing dotdot keeps slash"
    (decode "file:///a/.." = Some "/");
  check "normalize keeps empty segment"
    (Prompt_attach.normalize_filepath "file:///a//b.png"
    = "/a//b.png");
  check "list entry keeps empty segment"
    (Prompt_attach.parse_filepaths
       "file:///a//b.png file:///c.png"
    = [ "/a//b.png"; "/c.png" ]);

  (* /cd directory options: localeCompare order, no symlink dirs *)
  let dir = Filename.temp_file "par446" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  List.iter
    (fun name -> Unix.mkdir (Filename.concat dir name) 0o755)
    [ "Zebra"; "apple"; "Banana"; ".hidden" ];
  Unix.mkdir (Filename.concat dir "apple/inner") 0o755;
  let oc = open_out_bin (Filename.concat dir "file.txt") in
  close_out oc;
  (try Unix.symlink (Filename.concat dir "apple")
         (Filename.concat dir "linkdir")
   with Unix.Unix_error _ -> ());
  let candidates =
    { Tui_input.no_candidates with directory_root = dir }
  in
  let values query =
    let options, failed = Tui_input.directory_options candidates query in
    check "directory search did not fail" (not failed);
    List.map (fun (o : Tui_input.completion_option) -> o.value) options
  in
  check "locale order, dot dir hidden, symlink dir excluded"
    (values "" = [ "apple/"; "Banana/"; "Zebra/" ]);
  check "leaf query still case-insensitive"
    (values "z" = [ "Zebra/" ]);
  check "exact row then inner directories"
    (values "apple/" = [ "apple/"; "apple/inner/" ]);

  (* autocomplete row description gate *)
  let session = Session.create_new ~title:"par446" () in
  let tui =
    Tui.create ~agent:"build" ~model:"m0" ~provider:"p0"
      ~directory:"/tmp/proj" session
  in
  let state = Tui_app.create ~width:60 ~height:40 tui in
  let row description =
    let option : Tui_input.completion_option =
      {
        display = "@skill";
        value = "skill";
        description;
        kind = Tui_input.OSkill;
        is_directory = false;
        aliases = [];
        queueable = false;
        takes_arguments = false;
        command_id = None;
        plugin_owner = None;
        server_path = None;
      }
    in
    let input =
      {
        (Tui_input.of_text "@s") with
        autocomplete =
          Some
            {
              Tui_input.mode = Tui_input.Reference;
              index = 0;
              query = "s";
              options = [ option ];
              selected = 0;
              failed = false;
              confirming = None;
            };
      }
    in
    match
      Tui_app.autocomplete_lines ~width:40 { state with input }
    with
    | [ row ] -> row
    | _ -> failwith "par446: one autocomplete row"
  in
  check "empty description renders like none" (row (Some "") = row None);
  check "whitespace description keeps its space segment"
    (row (Some "   ") <> row None);
  check "real description renders"
    (row (Some "does things") <> row None);

  (* parseSlashHead with /\s/ *)
  let nbsp = "\xc2\xa0" in
  let ideographic = "\xe3\x80\x80" in
  let feff = "\xef\xbb\xbf" in
  let nel = "\xc2\x85" in
  check "nbsp separator"
    (Tui_util.parse_slash_head ~any_whitespace:true
       ("/cd" ^ nbsp ^ "/tmp")
    = Some ("cd", "/tmp", 3));
  check "ideographic space separator"
    (Tui_util.parse_slash_head ~any_whitespace:true
       ("/cd" ^ ideographic ^ "/tmp")
    = Some ("cd", "/tmp", 3));
  check "feff separator"
    (Tui_util.parse_slash_head ~any_whitespace:true
       ("/cd" ^ feff ^ "/tmp")
    = Some ("cd", "/tmp", 3));
  check "nel is not js whitespace"
    (Tui_util.parse_slash_head ~any_whitespace:true
       ("/cd" ^ nel ^ "/tmp")
    = Some ("cd" ^ nel ^ "/tmp", "", 8));
  check "default separator stays space/tab/newline"
    (Tui_util.parse_slash_head ("/cd" ^ nbsp ^ "/tmp")
    = Some ("cd" ^ nbsp ^ "/tmp", "", 8));
  check "end counts utf16 units"
    (Tui_util.parse_slash_head "/\xf0\x9f\x98\x80 x"
    = Some ("\xf0\x9f\x98\x80", "x", 3));
  check "no separator end counts utf16 units"
    (Tui_util.parse_slash_head "/\xf0\x9f\x98\x80"
    = Some ("\xf0\x9f\x98\x80", "", 3));
  print_endline "par446 ok"
