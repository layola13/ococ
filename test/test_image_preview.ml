open Ocaml_opencode_lib

let check name cond =
  if not cond then begin
    Printf.eprintf "FAIL %s\n" name;
    exit 1
  end

(* 2x1 RGBA PNG, zlib stored block (no compression) *)
let png_2x1 =
  let raw = "\x00\xff\x00\x00\xff\x00\xff\x00\xff" in
  let stored =
    "\x78\x01\x01\x09\x00\xf6\xff" ^ raw ^ "\x00\x00\x00\x00"
  in
  let chunk kind data =
    let len = String.length data in
    Printf.sprintf "%c%c%c%c%s%s\x00\x00\x00\x00"
      (Char.chr (len lsr 24)) (Char.chr (len lsr 16))
      (Char.chr (len lsr 8)) (Char.chr len) kind data
  in
  "\x89PNG\r\n\x1a\n"
  ^ chunk "IHDR" "\x00\x00\x00\x02\x00\x00\x00\x01\x08\x06\x00\x00\x00"
  ^ chunk "IDAT" stored
  ^ chunk "IEND" ""

let () =
  (match Image_decode.decode_rgba png_2x1 with
   | Some (2, 1, pixels) ->
       check "png red" (Char.code pixels.[0] = 255 && Char.code pixels.[1] = 0);
       check "png green"
         (Char.code pixels.[4] = 0 && Char.code pixels.[5] = 255)
   | _ -> check "png decode" false);
  check "jpeg needs engine" (Image_decode.decode_rgba "\xff\xd8\xff\xe0" = None);
  (* protocol detection *)
  let env pairs name = List.assoc_opt name pairs in
  check "iterm2"
    (Tui_graphics.protocol_of_env (env [ ("TERM_PROGRAM", "iTerm.app") ])
     = Tui_graphics.Iterm2);
  check "kitty"
    (Tui_graphics.protocol_of_env (env [ ("KITTY_WINDOW_ID", "1") ])
     = Tui_graphics.Kitty);
  check "blocks fallback"
    (Tui_graphics.protocol_of_env (env [ ("TERM", "xterm-256color") ])
     = Tui_graphics.Blocks);
  let esc = Tui_graphics.iterm2_encode ~cols:10 ~rows:5 "abc" in
  check "iterm2 osc" (String.sub esc 0 11 = "\x1b]1337;File");
  (* web container detection *)
  check "cloud shell"
    (match
       Image_web_preview.container_of_env
         (env [ ("CLOUD_SHELL", "true"); ("WEB_HOST", "abc.cloudshell.dev") ])
     with
     | Image_web_preview.Cloud_shell _ -> true
     | _ -> false);
  check "no container"
    (Image_web_preview.container_of_env (env []) = Image_web_preview.No_container);
  (* gallery registry + token gate *)
  let tmp = Filename.temp_file "imgprev" ".png" in
  let oc = open_out_bin tmp in
  output_string oc png_2x1;
  close_out oc;
  let id, token = Image_web_preview.register [ tmp ] in
  (match
     Image_web_preview.handle ~path:("/image-preview/" ^ id)
       ~query:("token=" ^ token)
   with
   | Some (200, _, body) ->
       check "gallery html"
         (String.length body > 100
         && String.sub body 0 9 = "<!DOCTYPE")
   | _ -> check "gallery html" false);
  (match
     Image_web_preview.handle ~path:("/image-preview/" ^ id ^ "/0")
       ~query:("token=" ^ token)
   with
   | Some (200, "image/png", body) -> check "gallery file" (body = png_2x1)
   | _ -> check "gallery file" false);
  (match
     Image_web_preview.handle ~path:("/image-preview/" ^ id)
       ~query:"token=wrong"
   with
   | Some (403, _, _) -> ()
   | _ -> check "token gate" false);
  Image_web_preview.unregister id;
  (match
     Image_web_preview.handle ~path:("/image-preview/" ^ id)
       ~query:("token=" ^ token)
   with
   | Some (403, _, _) -> ()
   | _ -> check "unregister" false);
  Sys.remove tmp;
  print_endline "test_image_preview ok"
