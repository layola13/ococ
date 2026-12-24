(* cxu explorer panel: /cxu-explorer opens the in-TUI file
   panel (dialog select/prompt/confirm/alert). Drives the
   plugin tui executable over its NDJSON protocol with dialog
   answers, like the host does. Covers the current flow:
   browse/up, empty folder, new file -> line editor, move
   escape refusal, preview truncation + binary hint, search
   no-hit, clipboard surviving panel close (+ clear), and
   the hidden toggle surviving panel close. *)
let check name condition =
  if not condition then failwith ("FAIL: " ^ name)

let contains text needle =
  let n = String.length needle and m = String.length text in
  let rec go i =
    i + n <= m && (String.sub text i n = needle || go (i + 1))
  in
  n = 0 || go 0

let write path content =
  let oc = open_out path in
  output_string oc content;
  close_out oc

let () =
  let repo =
    let rec go dir depth =
      if
        Sys.file_exists (Filename.concat dir "lib/plugin_sdk.ml")
        && Sys.file_exists (Filename.concat dir "dune-project")
      then dir
      else if depth = 0 then failwith "repo root not found"
      else go (Filename.dirname dir) (depth - 1)
    in
    go (Sys.getcwd ()) 6
  in
  let plugin = Filename.concat repo "plugins/cxu" in
  check "build.sh"
    (Sys.command
       (Printf.sprintf "cd %s && ./build.sh >/dev/null 2>&1"
          (Filename.quote plugin))
     = 0);
  let root = Filename.temp_file "cxu-explorer-test" "" in
  Sys.remove root;
  Unix.mkdir root 0o755;
  Unix.mkdir (Filename.concat root "src") 0o755;
  Unix.mkdir (Filename.concat root "empty") 0o755;
  write (Filename.concat root "src/main.ml") "let x = 1\n";
  write (Filename.concat root "README.md") "# hi\n";
  write (Filename.concat root ".hidden") "secret\n";
  write (Filename.concat root "big.txt")
    (String.concat ""
       (List.init 250 (fun i -> Printf.sprintf "line %d\n" (i + 1))));
  write (Filename.concat root "bin.dat") "a\000b";
  Unix.putenv "CXU_EXPLORER_ROOT" root;
  Unix.putenv "CXU_EXPLORER_CLIPBOARD_FILE"
    (Filename.concat (Filename.dirname root)
       "cxu-explorer-test-clipboard");
  let tui = Filename.concat plugin "tui" in
  let stdin, stdout, _stderr =
    Unix.open_process_full tui (Unix.environment ())
  in
  let last_seq = ref 0 in
  let note_seq line =
    let marker = "\"seq\":" in
    let n = String.length marker and m = String.length line in
    let rec find i =
      if i + n > m then ()
      else if String.sub line i n = marker then begin
        let j = ref (i + n) in
        while
          !j < m && line.[!j] >= '0' && line.[!j] <= '9'
        do
          incr j
        done;
        last_seq :=
          int_of_string (String.sub line (i + n) (!j - i - n))
      end
      else find (i + 1)
    in
    find 0
  in
  let send line =
    output_string stdout (line ^ "\n");
    flush stdout;
    (* toasts are fire-and-forget lines before the dialog *)
    let rec read_reply () =
      let reply = input_line stdin in
      if contains reply "\"type\":\"toast\"" then
        reply ^ "\n" ^ read_reply ()
      else reply
    in
    let reply = read_reply () in
    note_seq reply;
    reply
  in
  (* answer the pending dialog; [value] is raw JSON *)
  let answer value =
    send
      (Printf.sprintf {|{"type":"dialog_result","seq":%d,"value":%s}|}
         !last_seq value)
  in
  let select index = answer (string_of_int index) in
  let esc () = answer "null" in
  let ready = input_line stdin in
  note_seq ready;
  check "ready cxu" (contains ready "\"cxu\"");
  check "slash cxu-explorer" (contains ready "cxu-explorer");
  check "no per-action slash"
    (not (contains ready "cxu-explorer-tree"));
  (* root entries sorted dirs-first then name: empty, src,
     big.txt, bin.dat, README.md (5); actions: new file,
     new folder, search, hidden, refresh, up. Selecting an
     entry opens its menu (Open folder / Open (preview) /
     Edit / Rename / Copy / Cut / Move / Delete / Back). *)
  let dialog = send {|{"type":"dispatch","id":"cxu-explorer"}|} in
  check "panel dialog" (contains dialog "\"kind\":\"select\"");
  check "tree shows src" (contains dialog "src");
  check "hidden off" (not (contains dialog ".hidden"));
  (* enter src via its menu, back up (entries 1 + up 5) *)
  let _dialog = select 1 in
  let dialog = select 0 in
  check "expanded main.ml" (contains dialog "main.ml");
  let dialog = select 6 in
  check "back to root" (contains dialog "README.md");
  (* empty folder shows its empty state *)
  let _dialog = select 0 in
  let dialog = select 0 in
  check "empty folder text" (contains dialog "This folder is empty.");
  let dialog = esc () in
  check "esc up to root" (contains dialog "README.md");
  (* new file (action index 5) opens the line editor *)
  let dialog = select 5 in
  check "new file prompt" (contains dialog "\"kind\":\"prompt\"");
  let dialog = answer {|"note.txt"|} in
  check "editor opens created file" (contains dialog "note.txt");
  check "editor title lines+language"
    (contains dialog "0 lines" && contains dialog "Plain Text");
  check "file created"
    (Sys.file_exists (Filename.concat root "note.txt"));
  let dialog = esc () in
  check "panel again with note" (contains dialog "note.txt");
  (* entries now 6: empty, src, big.txt, bin.dat, note.txt,
     README.md *)
  (* Move escape: README menu -> Move to ../outside refused *)
  let dialog = select 5 in
  check "entry menu" (contains dialog "Move to");
  let dialog = select 5 in
  check "move prompt" (contains dialog "\"kind\":\"prompt\"");
  let dialog = answer {|"../cxu100-outside-xyz"|} in
  check "move escape refused"
    (contains dialog "escapes workspace root");
  check "readme intact"
    (Sys.file_exists (Filename.concat root "README.md"));
  check "outside not created"
    (not
       (Sys.file_exists
          (Filename.concat (Filename.dirname root)
             "cxu100-outside-xyz")));
  let dialog = esc () in
  check "back after move alert" (contains dialog "README.md");
  (* preview truncation: big.txt menu -> Open (preview) *)
  let _dialog = select 2 in
  let dialog = select 0 in
  check "preview truncation note"
    (contains dialog "truncated: showing first 200");
  let dialog = esc () in
  check "back after preview" (contains dialog "big.txt");
  (* binary preview is a hint, not an error *)
  let _dialog = select 3 in
  let dialog = select 0 in
  check "binary preview hint" (contains dialog "Binary file");
  (* short preview is a toast; the same reply already carries
     the next browse dialog, so no Esc here *)
  (* search with no hits says so (search action index 6+2) *)
  let dialog = select 8 in
  check "search prompt" (contains dialog "\"kind\":\"prompt\"");
  let dialog = answer {|"zzz-no-hit"|} in
  check "search no hit text" (contains dialog "No matching files");
  let dialog = select 1 in
  check "back after search" (contains dialog "README.md");
  (* clipboard survives panel close; clear removes it *)
  let _dialog = select 5 in
  let dialog = select 3 in
  check "copy alert" (contains dialog "Copied README.md");
  let dialog = esc () in
  check "paste offered" (contains dialog "Paste README.md");
  check "clear offered" (contains dialog "Clear clipboard");
  let result = esc () in
  check "dispatch result" (contains result "dispatch_result");
  let dialog = send {|{"type":"dispatch","id":"cxu-explorer"}|} in
  check "clipboard across panels" (contains dialog "Paste README.md");
  (* paste into same folder: already exists, clipboard kept *)
  let dialog = select 11 in
  check "paste same dir error" (contains dialog "are the same");
  let dialog = esc () in
  check "clipboard kept after failed paste"
    (contains dialog "Clear clipboard");
  let dialog = select 12 in
  check "clipboard cleared" (not (contains dialog "Clear clipboard"));
  let result = esc () in
  check "dispatch result 2" (contains result "dispatch_result");
  (* hidden toggle survives panel close *)
  let _dialog = send {|{"type":"dispatch","id":"cxu-explorer"}|} in
  let dialog = select 9 in
  check "hidden on" (contains dialog ".hidden");
  let result = esc () in
  check "dispatch result 3" (contains result "dispatch_result");
  let dialog = send {|{"type":"dispatch","id":"cxu-explorer"}|} in
  check "hidden across panels" (contains dialog ".hidden");
  (* entries with hidden: empty, src, .hidden, big.txt,
     bin.dat, note.txt, README.md (7); hide action 7+3 *)
  let dialog = select 10 in
  check "hidden off again" (not (contains dialog ".hidden"));
  let result = esc () in
  check "dispatch result 4" (contains result "dispatch_result");
  ignore (Unix.close_process_full (stdin, stdout, _stderr));
  print_endline "test_cxuexplorer ok"
