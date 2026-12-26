(* cd slash forms (user report 2026-12-26): "//cd ococ" went to
   the model as an ordinary prompt, "/cd../ococ/" sat in an
   empty "No matching commands" popup eating Enter. Upstream
   parseSlashHead (prompt/parse.ts) matches no command for
   either form, so upstream sends them to the model too; ococ
   deliberately normalizes the cd forms to "/cd <path>" and
   completes directories for them. "/cd ococ" already switched
   (home and session, pty-verified); "/cdfoo", "/cd.txt" and
   "//models" stay ordinary prompts. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("cd_slash: " ^ name)

let () =
  let n = Tui_input.normalize_cd_slash in
  check "double slash" (n "//cd ococ" = "/cd ococ");
  check "double slash bare" (n "//cd" = "/cd");
  check "double slash glued" (n "//cd../ococ/" = "/cd ../ococ/");
  check "glued parent" (n "/cd../ococ/" = "/cd ../ococ/");
  check "glued dot" (n "/cd./sub" = "/cd ./sub");
  check "glued abs" (n "/cd/tmp" = "/cd /tmp");
  check "glued home" (n "/cd~/proj" = "/cd ~/proj");
  check "glued tilde" (n "/cd~" = "/cd ~");
  check "plain unchanged" (n "/cd ococ" = "/cd ococ");
  check "cdfoo unchanged" (n "/cdfoo bar" = "/cdfoo bar");
  check "cd.txt unchanged" (n "/cd.txt" = "/cd.txt");
  check "double models unchanged" (n "//models" = "//models");
  check "prompt unchanged" (n "hello /cd ococ" = "hello /cd ococ");
  (* directory completion index for the normalized forms *)
  let idx text = Tui_input.directory_argument_index text (String.length text) in
  check "index plain" (idx "/cd ococ" = Some 4);
  check "index double" (idx "//cd ococ" = Some 5);
  check "index glued" (idx "/cd../ococ/" = Some 3);
  check "index double glued" (idx "//cd../ococ/" = Some 4);
  check "index cdfoo none" (idx "/cdfoo bar" = None);
  (* submit dispatch: Cd_directory, never a model prompt *)
  let session = Session.create_new ~title:"CdSlash" () in
  Session.add_user session "first question";
  let tui =
    Tui.create ~agent:"build" ~model:"m0" ~provider:"p0"
      ~directory:"/tmp" ~color_enabled:false session
  in
  let app =
    Tui_app.create ~width:100 ~height:30
      ~candidates:Tui_input.no_candidates tui
  in
  let action text = snd (Tui_app.submit_prompt app text) in
  check "submit plain" (action "/cd ococ" = Tui_app.Cd_directory "ococ");
  check "submit double" (action "//cd ococ" = Tui_app.Cd_directory "ococ");
  check "submit glued"
    (action "/cd../ococ/" = Tui_app.Cd_directory "../ococ/");
  check "submit double glued"
    (action "//cd../ococ/" = Tui_app.Cd_directory "../ococ/");
  check "submit abs" (action "/cd/tmp" = Tui_app.Cd_directory "/tmp");
  check "submit double bare stays"
    (action "//cd" = Tui_app.Continue);
  (match action "//models" with
   | Tui_app.Submit _ | Tui_app.Command _ -> ()
   | _ -> check "double models not cd" false);
  print_endline "cd_slash ok"
