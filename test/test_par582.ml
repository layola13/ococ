(* par582: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run:
   component/prompt/{index,local-attachment}.tsx/ts,
   component/prompt/draft-stash.ts, prompt/history.tsx).

   Gap fixed: restoreExtmarksFromPrompt's file side effects were
   missing.  Every prompt put back in the composer (history
   recall, stash restore, tab draft on remount, undo/fork
   append, editor result, submit restore, redo removal) runs
   localizeVideos + keepPromptMedia + readKeptImages in the
   original: an unmentioned file:// video without a path gets
   its local path at once (so history/stash keep it and sending
   notices when it is gone), each kept file under
   state/prompt-media has its grace window restarted, and a kept
   image goes back to its bytes for preview/deduplication.  The
   replica restored the chips verbatim, so an undo-restored
   video stayed a server file, a stash-recalled kept image
   could be pruned under the draft, and its preview/dedup never
   saw the bytes again.  Editor-context and the composer draft
   media strip remain the known gaps recorded earlier. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par582: " ^ name)

let root =
  Filename.concat (Filename.get_temp_dir_name ())
    (Printf.sprintf "par582-%d" (Unix.getpid ()))

let mkdir path =
  try Unix.mkdir path 0o755 with Unix.Unix_error _ -> ()

let write path content =
  let oc = open_out_bin path in
  output_string oc content;
  close_out oc;
  path

let chip ?(name = None) ?(path = None) ?(server = None) ~label uri :
    Tui_input.file_chip =
  {
    uri;
    name;
    description = None;
    path;
    server;
    label;
    start = 0;
    stop = String.length label;
  }

let () =
  mkdir root;
  let state_dir = Filename.concat root "state" in
  mkdir state_dir;
  let media_dir = Filename.concat state_dir "prompt-media" in
  mkdir media_dir;
  let restore = Prompt_attach.restore_files state_dir in

  (* --- localizeVideos: unmentioned file:// video gets its
         path; @ mention, remote server, foreign host and an
         encoded separator do not --- *)
  let video =
    chip ~label:"[Video 1]" ~server:(Some "http://server")
      "file:///tmp/clip.mkv"
  in
  (match restore [ video ] with
   | [ f ] ->
       check "video localized" (f.path = Some "/tmp/clip.mkv");
       check "video uri kept" (f.uri = "file:///tmp/clip.mkv");
       check "video server kept" (f.server = Some "http://server")
   | _ -> check "video restore shape" false);
  (match restore [ { video with label = "@clip.mkv" } ] with
   | [ f ] -> check "mention video not localized" (f.path = None)
   | _ -> check "mention restore shape" false);
  (match
     Prompt_attach.restore_files ~local_server:false state_dir [ video ]
   with
   | [ f ] -> check "remote video not localized" (f.path = None)
   | _ -> check "remote restore shape" false);
  (match restore [ { video with path = Some "" } ] with
   | [ f ] -> check "empty path localized" (f.path = Some "/tmp/clip.mkv")
   | _ -> check "empty path restore shape" false);
  (match restore [ chip ~label:"[Video 1]" "file://example.com/clip.mp4" ]
   with
   | [ f ] -> check "foreign host not localized" (f.path = None)
   | _ -> check "foreign restore shape" false);
  (match restore [ chip ~label:"[Video 1]" "file:///tmp/a%2fb.mp4" ] with
   | [ f ] -> check "encoded separator not localized" (f.path = None)
   | _ -> check "encoded restore shape" false);
  (match restore [ chip ~label:"[Video 1]" "file:///tmp/clip.xyz" ] with
   | [ f ] -> check "non-video not localized" (f.path = None)
   | _ -> check "non-video restore shape" false);

  (* --- keepPromptMedia + readKeptImages: a kept image under
         prompt-media is touched and read back to bytes; one
         outside is read but not touched; an unreadable or
         non-image kept file stays a file: uri --- *)
  let old = Unix.gettimeofday () -. (48. *. 60. *. 60.) in
  let kept = write (Filename.concat media_dir "abc.png") "x" in
  Unix.utimes kept old old;
  let image =
    chip ~label:"[Image 1]" ~path:(Some kept) ("file://" ^ kept)
  in
  (match restore [ image ] with
   | [ f ] ->
       check "kept image read back"
         (f.uri = "data:image/png;base64,eA==");
       check "kept image path kept" (f.path = Some kept);
       check "kept image grace restarted"
         ((Unix.stat kept).Unix.st_mtime > old +. 3600.)
   | _ -> check "image restore shape" false);
  let outside = write (Filename.concat root "outside.heic") "x" in
  Unix.utimes outside old old;
  (match
     restore
       [ chip ~label:"[Image 1]" ~path:(Some outside)
           ("file://" ^ outside) ]
   with
   | [ f ] ->
       check "outside image read back"
         (f.uri = "data:image/heic;base64,eA==");
       check "outside image not touched"
         ((Unix.stat outside).Unix.st_mtime < old +. 3600.)
   | _ -> check "outside restore shape" false);
  let gone = Filename.concat media_dir "gone.png" in
  (match
     restore [ chip ~label:"[Image 1]" ~path:(Some gone) ("file://" ^ gone) ]
   with
   | [ f ] -> check "unreadable image stays file uri" (f.uri = "file://" ^ gone)
   | _ -> check "gone restore shape" false);
  let pdf = write (Filename.concat media_dir "doc.pdf") "x" in
  (match
     restore [ chip ~label:"[PDF 1]" ~path:(Some pdf) ("file://" ^ pdf) ]
   with
   | [ f ] -> check "kept pdf not read back" (f.uri = "file://" ^ pdf)
   | _ -> check "pdf restore shape" false);
  (match
     restore
       [ chip ~label:"[Video 1]" ~path:(Some "/tmp/clip.mp4")
           "file:///tmp/clip.mp4" ]
   with
   | [ f ] ->
       check "kept video stays file uri" (f.uri = "file:///tmp/clip.mp4")
   | _ -> check "kept video restore shape" false)

(* --- composer restore paths: stash restore, history recall,
       tab draft remount and undo append all restore the files --- *)

let () =
  let xdg_state = Filename.concat root "xdg-state" in
  mkdir xdg_state;
  Unix.putenv "XDG_STATE_HOME" xdg_state;
  let session = Session.create_new ~title:"par582" () in
  let tui =
    Tui.create ~agent:"build" ~model:"m" ~provider:"p"
      ~directory:"/tmp/proj" ~color_enabled:false session
  in
  let state = Tui_app.create ~width:120 ~height:36 tui in
  let app_state = Filename.concat xdg_state "opencode" in
  mkdir app_state;
  let media_dir = Filename.concat app_state "prompt-media" in
  mkdir media_dir;
  let old = Unix.gettimeofday () -. (48. *. 60. *. 60.) in
  let kept = write (Filename.concat media_dir "def.png") "x" in
  Unix.utimes kept old old;
  let entry : Tui_input.history_entry =
    {
      text = "[Video 1] [Image 1]";
      mode = Tui_input.Normal;
      pasted = [];
      mentions = [];
      files =
        [
          chip ~label:"[Video 1]" "file:///tmp/clip.webm";
          {
            (chip ~label:"[Image 1]" ~path:(Some kept)
               ("file://" ^ kept))
            with
            start = 10;
            stop = 19;
          };
        ];
    }
  in
  let restored_files files =
    match files with
    | [ video; image ] ->
        video.Tui_input.path = Some "/tmp/clip.webm"
        && image.Tui_input.uri = "data:image/png;base64,eA=="
    | _ -> false
  in
  let state' = Tui_app.restore_stash_prompt state entry in
  check "stash restore restores files"
    (restored_files state'.Tui_app.input.Tui_input.files);
  check "stash restore restarts grace"
    ((Unix.stat kept).Unix.st_mtime > old +. 3600.);
  let state =
    {
      state with
      Tui_app.input =
        { (Tui_input.create ~history:[ entry ] ()) with text = "" };
    }
  in
  let state, _ = Tui_app.step_input state Tui_input.Up in
  check "history recall restores files"
    (restored_files state.Tui_app.input.Tui_input.files);
  let other = Session.create_new ~title:"par582 other" () in
  let draft =
    {
      (Tui_input.of_text entry.text) with
      Tui_input.files = entry.files;
    }
  in
  let state =
    { state with Tui_app.tab_drafts = [ (Session.id other, draft) ] }
  in
  let state = Tui_app.switch_session state other in
  check "tab draft remount restores files"
    (restored_files state.Tui_app.input.Tui_input.files);
  let state =
    Tui_app.revert_settled state ~restored_entry:entry
      ~restored_prompt:(Some entry.text)
  in
  check "undo append restores files"
    (match List.rev state.Tui_app.input.Tui_input.files with
     | image :: video :: _ ->
         video.Tui_input.path = Some "/tmp/clip.webm"
         && image.Tui_input.uri = "data:image/png;base64,eA=="
     | _ -> false);
  print_endline "par582 ok"
