(* Oracle for the tui_pixel SLA port: runs the REAL
   lib/tui_pixel.ml (plus real tui_theme/tui_util/tui/fuzzy/
   qr/tui_graphics) against stub faces for the unported
   dependencies (notty grid, tui_screens, tui_dialog,
   tui_dialogs, connect, image_resize). The SLA harness
   mirrors every scenario below with identical inputs and
   dump format; objdiff diffs the two outputs.

   Dump format: "IMG <name> <w>x<h>" then one line per row,
   cells joined by "|": "." void, ">" wide continuation,
   else escaped text "@" fghex6|"-" "/" bghex6|"-" plus
   "b" when bold. Escaping: backslash, "|", and control
   bytes as \xNN; other bytes raw. *)

module P = Tui_pixel
module I = Notty.I
module A = Notty.A

let esc s =
  let buf = Buffer.create (String.length s) in
  String.iter
    (fun c ->
      let code = Char.code c in
      if c = '\\' then Buffer.add_string buf "\\\\"
      else if c = '|' then Buffer.add_string buf "\\|"
      else if code < 32 || code = 127 then
        Buffer.add_string buf (Printf.sprintf "\\x%02x" code)
      else Buffer.add_char buf c)
    s;
  Buffer.contents buf

let hex6 = function
  | None -> "-"
  | Some color -> Printf.sprintf "%06x" color

let dump name image =
  Printf.printf "IMG %s %dx%d\n" name (I.width image) (I.height image);
  for y = 0 to I.height image - 1 do
    let cells =
      List.init (I.width image) (fun x ->
          match I.get image x y with
          | I.Void -> "."
          | I.Cont _ -> ">"
          | I.Text (attr, text) ->
              esc text ^ "@" ^ hex6 attr.A.fg ^ "/" ^ hex6 attr.A.bg
              ^ if attr.A.bold then "b" else "")
    in
    print_endline (String.concat "|" cells)
  done

let dump_opt name = function
  | None -> Printf.printf "IMG %s None\n" name
  | Some image -> dump name image

let scalar name value = Printf.printf "%s=%s\n" name value
let int_s name value = scalar name (string_of_int value)
let bool_s name value = scalar name (if value then "true" else "false")
let opt_s = function None -> "None" | Some s -> "Some(" ^ esc s ^ ")"

let dark = Tui_theme.opencode_dark
let light = Tui_theme.opencode_light

let base w h =
  let attr =
    A.(fg (rgb_888 ~r:200 ~g:30 ~b:30) ++ bg (rgb_888 ~r:20 ~g:20 ~b:120))
  in
  I.vcat (List.init h (fun _ -> I.string attr (String.make w '#')))

let hex_of_string = Image_resize.hex_of_string

let register_decode bytes pixels =
  let path =
    match Sys.getenv_opt "TP_DECODE_SCRIPT" with
    | Some path -> path
    | None -> "/tmp/tp_decode_script.txt"
  in
  let oc = open_out_gen [ Open_append; Open_creat ] 0o644 path in
  Printf.fprintf oc "%s=%s\n" (hex_of_string bytes)
    (match pixels with None -> "-" | Some p -> hex_of_string p);
  close_out oc

let png_bytes w h filler =
  let be32 n =
    String.init 4 (fun i -> Char.chr ((n lsr (24 - (8 * i))) land 255))
  in
  "\x89PNG\r\n\x1a\n" ^ "\x00\x00\x00\x0dIHDR" ^ be32 w ^ be32 h
  ^ "\x08\x06\x00\x00\x00" ^ filler

let rgba w h =
  let buf = Buffer.create (w * h * 4) in
  for y = 0 to h - 1 do
    for x = 0 to w - 1 do
      Buffer.add_char buf (Char.chr ((x * 60) land 255));
      Buffer.add_char buf (Char.chr ((y * 90) land 255));
      Buffer.add_char buf (Char.chr ((x + y) * 30 land 255));
      Buffer.add_char buf (Char.chr 255)
    done
  done;
  Buffer.contents buf

let red = Tui_theme.rgb 255 0 0
let blue = Tui_theme.rgb 0 0 255

let () =
  dump "fill" (P.fill ~width:6 ~height:2 (Tui_theme.rgb 10 20 30));
  dump "blank" (P.blank ~width:3 ~height:2);
  dump "text-wide" (P.text ~width:12 "ab\xe4\xb8\xad\xe6\x96\x87cd");
  dump "text-emoji" (P.text ~width:10 "a\xf0\x9f\x98\x80b");
  dump "text-combining" (P.text ~width:8 "e\xcc\x81x");
  dump "text-truncate" (P.text ~width:4 "abcdefgh");
  dump "text-fg-bg" (P.text ~fg:red ~bg:blue ~width:6 "hi");
  dump "text-bold" (P.text ~fg:red ~bg:blue ~bold:true ~width:6 "hi");
  dump "exact" (P.exact ~width:8 ~height:3 (P.text ~width:20 "hello world"));
  dump "exact-bg"
    (P.exact ~bg:(Tui_theme.rgb 1 2 3) ~width:5 ~height:2
       (P.text ~width:2 "x"));
  dump "row" (P.row ~width:9 (P.text ~width:3 "ab"));
  dump "row-bg"
    (P.row ~bg:(Tui_theme.rgb 9 9 9) ~width:9 (P.text ~width:3 "ab"));
  dump "vcat_exact"
    (P.vcat_exact ~width:6 [ P.text ~width:6 "one"; P.text ~width:6 "two" ]);
  dump "overlay" (P.overlay ~x:2 ~y:1 (P.text ~width:4 "TOP") (base 10 3));
  int_s "backdrop_alpha" P.backdrop_alpha;
  int_s "dim_channel" (P.dim_channel 200);
  let dim = P.dim_color (Tui_theme.rgb 200 100 50) in
  scalar "dim_color"
    (Printf.sprintf "%d,%d,%d" dim.Tui_theme.r dim.g dim.b);
  let sg = P.scrollbar_geometry ~height:10 ~total:100 ~view:20 ~offset:30 in
  scalar "scrollbar_geometry" (Printf.sprintf "%d,%d" (fst sg) (snd sg));
  let sg2 = P.scrollbar_geometry ~height:10 ~total:5 ~view:20 ~offset:0 in
  scalar "scrollbar_geometry-small"
    (Printf.sprintf "%d,%d" (fst sg2) (snd sg2));
  dump "scrollbar_image"
    (P.scrollbar_image ~theme:dark ~height:8 ~total:40 ~view:10 ~offset:10);
  dump "paragraph"
    (P.paragraph ~width:20 "the quick brown fox jumps over the lazy dog again");
  dump "paragraph-newlines"
    (P.paragraph ~width:20 "first line\nsecond line here ok");
  dump "paragraph-empty" (P.paragraph ~width:20 "");
  dump "paragraph-fg-bg"
    (P.paragraph ~fg:(Tui_theme.rgb 1 1 1) ~bg:(Tui_theme.rgb 2 2 2)
       ~width:16 "wrap these words please now");
  scalar "hard_wrap" (String.concat "|" (P.hard_wrap ~width:5 "abcdefghij klm"));
  dump "hard_paragraph" (P.hard_paragraph ~width:6 "abcdefghij");
  int_s "inset" P.inset;
  int_s "box_width-100-medium" (P.box_width ~width:100 Tui_dialog.Medium);
  int_s "box_width-40-large" (P.box_width ~width:40 Tui_dialog.Large);
  int_s "box_width-200-xlarge" (P.box_width ~width:200 Tui_dialog.Xlarge);
  bool_s "dialog_tight" (P.dialog_tight ~fit:true ~height:10 ~content_height:30);
  int_s "dialog_top"
    (P.dialog_top ~fit:true ~centered:false ~height:24 ~content_height:10
       ~tight:false);
  int_s "dialog_top-tight"
    (P.dialog_top ~fit:true ~centered:false ~height:24 ~content_height:10
       ~tight:true);
  dump "header_image" (P.header_image ~theme:dark ~width:40 "Settings");
  dump "header_image-close"
    (P.header_image ~close_label:"esc close" ~theme:dark ~width:40 "Settings");
  dump "header_image-light" (P.header_image ~theme:light ~width:40 "Settings");
  dump "header_image-legacy"
    (P.header_image ~new_designs:false ~theme:dark ~width:40 "Settings");
  dump "buttons_image"
    (P.buttons_image ~theme:dark ~width:40 ~hints:[ ("copy", "c") ] ~active:1
       [ "Cancel"; "Submit" ]);
  dump "buttons_image-hover0"
    (P.buttons_image ~theme:dark ~width:40 ~active:0 [ "Cancel"; "Submit" ]);
  dump "footer_band"
    (P.footer_band_image ~theme:dark ~box_width:60
       ~secondary:[ ("select", "up/down"); ("confirm", "enter") ]
       ~primary:[ ("copy code", "c"); ("open link", "enter") ]
       ());
  dump "footer_band-hover"
    (P.footer_band_image ~theme:dark ~box_width:60
       ~children:(P.text ~width:8 "3 models")
       ~secondary:[ ("select", "up/down") ]
       ~primary:[ ("copy code", "c"); ("open link", "enter") ]
       ~hovered:2 ());
  dump "footer_band-empty"
    (P.footer_band_image ~theme:dark ~box_width:60 ());
  dump "footer_band-actions"
    (P.footer_band_actions_image ~theme:dark ~box_width:60
       ~secondary:[ P.footer_action "select" "up/down" ]
       ~primary:[ P.footer_action ~color:red "copy" "c" ]
       ());
  dump "legacy-footer"
    (P.legacy_footer_image ~theme:dark ~width:60
       ~secondary:[ ("submit", "enter"); ("cancel", "esc") ]
       ~primary:[ ("copy", "c") ] ());
  dump "legacy_button"
    (P.legacy_button ~theme:dark ~padding:3 ~active:true "Submit");
  dump "legacy_button-inactive"
    (P.legacy_button ~theme:dark ~padding:3 ~active:false "Cancel");
  dump "legacy_buttons_row"
    (P.legacy_buttons_row ~theme:dark ~width:40 ~gap:2
       [
         P.legacy_button ~theme:dark ~padding:3 ~active:false "Cancel";
         P.legacy_button ~theme:dark ~padding:3 ~active:true "Submit";
       ]);
  let body = P.paragraph ~width:30 "dialog body text wraps here ok" in
  let dialog ?base ?new_designs ?footer ?buttons ?legacy_footer
      ?(centered = false) ?fit ?bleed_body ?close_label ?title_prefix
      ~width ~height () =
    P.dialog_image ?base ?new_designs ?footer ?buttons ?legacy_footer
      ?fit ?bleed_body ?close_label ?title_prefix ~theme:dark
      ~width ~height ~size:Tui_dialog.Medium ~centered
      ~title:"Title" ~body ()
  in
  dump "dialog-new" (dialog ~width:80 ~height:24 ());
  dump "dialog-legacy" (dialog ~new_designs:false ~width:80 ~height:24 ());
  dump "dialog-footer"
    (dialog
       ~footer:
         (P.footer_band_image ~theme:dark ~box_width:60
            ~secondary:[ ("a", "x") ] ())
       ~width:80 ~height:24 ());
  dump "dialog-buttons"
    (dialog
       ~buttons:
         (P.buttons_image ~theme:dark ~width:54 ~active:0 [ "Cancel"; "OK" ])
       ~width:80 ~height:24 ());
  dump "dialog-buttons-legacy-footer"
    (dialog
       ~buttons:
         (P.buttons_image ~theme:dark ~width:54 ~active:0 [ "Cancel"; "OK" ])
       ~legacy_footer:([ ("hint", "h") ], [])
       ~width:80 ~height:24 ());
  dump "dialog-buttons-legacy-old"
    (dialog ~new_designs:false
       ~buttons:
         (P.buttons_image ~theme:dark ~width:54 ~active:0 [ "Cancel"; "OK" ])
       ~legacy_footer:([ ("hint", "h") ], [])
       ~width:80 ~height:24 ());
  dump "dialog-legacy-footer-nobuttons"
    (dialog ~new_designs:false
       ~legacy_footer:([ ("submit", "enter") ], [ ("copy", "c") ])
       ~width:80 ~height:24 ());
  dump "dialog-centered" (dialog ~centered:true ~width:80 ~height:24 ());
  dump "dialog-fit" (dialog ~fit:true ~width:80 ~height:24 ());
  dump "dialog-tight" (dialog ~fit:true ~width:80 ~height:8 ());
  dump "dialog-narrow" (dialog ~width:30 ~height:20 ());
  dump "dialog-base" (dialog ~base:(base 80 24) ~width:80 ~height:24 ());
  dump "dialog-bleed"
    (dialog ~bleed_body:true ~close_label:"esc close"
       ~title_prefix:"Usage \xe2\x80\xba " ~width:80 ~height:24 ())

let pair_info : Tui_screens.pair_info =
  {
    links = [ "https://example.com/a"; "https://example.com/b" ];
    localhost = Some "http://localhost:4096";
    minutes = 15;
    loopback = false;
  }

let () =
  bool_s "pair_horizontal-100" (P.pair_horizontal ~width:100);
  bool_s "pair_horizontal-70" (P.pair_horizontal ~width:70);
  int_s "pair_left_width" P.pair_left_width;
  dump "pair-loading"
    (P.pair_image ~theme:dark ~width:100 ~height:30
       Tui_screens.Pair_loading);
  dump "pair-loaded"
    (P.pair_image ~theme:dark ~width:100 ~height:30
       (Tui_screens.Pair_loaded pair_info));
  dump "pair-loaded-narrow"
    (P.pair_image ~theme:dark ~width:70 ~height:30
       (Tui_screens.Pair_loaded pair_info));
  dump "pair-failed"
    (P.pair_image ~theme:dark ~width:100 ~height:30
       (Tui_screens.Pair_failed "network unreachable"));
  dump "pair-body"
    (P.pair_body_image ~theme:dark ~width:60 ~height:10
       (Tui_screens.Pair_failed "network unreachable"));
  dump "pair-content"
    (P.pair_content_image ~theme:dark ~terminal_width:100 ~width:82
       pair_info);
  let states =
    [
      ("checking", Tui_screens.Update_checking);
      ("available", Tui_screens.Update_available);
      ("available-version", Tui_screens.Update_available_version "2.0.0");
      ("installing", Tui_screens.Update_installing "2.0.0");
      ("installed", Tui_screens.Update_installed);
      ("installed-version", Tui_screens.Update_installed_version "2.0.0");
      ("current", Tui_screens.Update_current);
      ("unavailable", Tui_screens.Update_unavailable "no channel");
      ("failed", Tui_screens.Update_failed "download failed");
      ("check-failed", Tui_screens.Update_check_failed "offline");
    ]
  in
  List.iter
    (fun (name, state) ->
      dump ("update-" ^ name)
        (P.update_image ~theme:dark ~width:80 ~height:24 ~active:1 state))
    states;
  let toast variant : Tui_screens.toast =
    Tui_screens.toast_make ~title:"Saved" ~variant
      "Your changes were saved to disk"
  in
  let queue toast : Tui_screens.toast_queue =
    { Tui_screens.toast_empty with current = Some toast }
  in
  List.iter
    (fun (name, variant) ->
      dump_opt ("toast-" ^ name)
        (P.toast_image ~theme:dark ~width:60 (queue (toast variant))))
    [
      ("info", Tui_screens.Toast_info);
      ("success", Tui_screens.Toast_success);
      ("warning", Tui_screens.Toast_warning);
      ("error", Tui_screens.Toast_error);
    ];
  dump_opt "toast-no-title"
    (P.toast_image ~theme:dark ~width:60
       (queue
          (Tui_screens.toast_make ~variant:Tui_screens.Toast_info
             "plain message")));
  dump_opt "toast-action-hovered"
    (P.toast_image ~hovered:true ~theme:dark ~width:60
       (queue
          (Tui_screens.toast_make ~title:"Update" ~action_label:"restart"
             ~variant:Tui_screens.Toast_warning "a new version is ready")));
  dump_opt "toast-none"
    (P.toast_image ~theme:dark ~width:60 Tui_screens.toast_empty);
  dump "toast-overlay"
    (P.overlay_toast_image ~theme:dark ~width:60 ~height:10
       (queue (toast Tui_screens.Toast_success))
       (base 60 10));
  scalar "toast_box"
    (match P.toast_box ~theme:dark ~width:60 (queue (toast Tui_screens.Toast_info)) with
     | None -> "None"
     | Some (x, y, w, h) -> Printf.sprintf "%d,%d,%d,%d" x y w h);
  let fit = P.image_fit ~width:10 ~height:10 ~src_width:4 ~src_height:2 in
  scalar "image_fit" (Printf.sprintf "%d,%d" (fst fit) (snd fit));
  let fit2 =
    P.image_fit ~width:20 ~height:10 ~src_width:100 ~src_height:50
  in
  scalar "image_fit-big" (Printf.sprintf "%d,%d" (fst fit2) (snd fit2));
  let pixels = rgba 4 4 in
  scalar "sample_pixels"
    (String.concat ";"
       (List.concat_map
          (fun row ->
            List.map
              (fun (r, g, b) -> Printf.sprintf "%d,%d,%d" r g b)
              (Array.to_list row))
          (Array.to_list
             (P.sample_pixels ~bg:blue ~src_width:4 ~src_height:4 ~cols:2
                ~rows:2 pixels))));
  dump "halfblock"
    (P.halfblock_image ~bg:blue ~src_width:4 ~src_height:4 ~width:4
       ~height:2 pixels);
  scalar "bytes-data-uri"
    (opt_s
       (Option.map hex_of_string
          (P.image_bytes_of_uri "data:image/png;base64,aGVsbG8=")));
  scalar "bytes-data-uri-bad"
    (opt_s (P.image_bytes_of_uri "data:image/png;base64,!!!"));
  scalar "bytes-http" (opt_s (P.image_bytes_of_uri "http://x/y.png"));
  let png = png_bytes 4 2 "filler-data" in
  register_decode png (Some (rgba 4 2));
  let png2 = png_bytes 8 8 "other" in
  register_decode png2 None;
  let path = "/tmp/tp_oracle_image.png" in
  let oc = open_out_bin path in
  output_string oc png;
  close_out oc;
  scalar "bytes-file"
    (opt_s (Option.map hex_of_string (P.image_bytes_of_uri path)));
  scalar "bytes-file-uri"
    (opt_s
       (Option.map hex_of_string
          (P.image_bytes_of_uri ("file://" ^ path))));
  scalar "bytes-missing"
    (opt_s (P.image_bytes_of_uri "/tmp/tp_oracle_missing.png"));
  dump_opt "image_of_uri"
    (P.image_of_uri ~theme:dark ~width:20 ~height:10 path);
  dump_opt "image_of_uri-cached"
    (P.image_of_uri ~theme:dark ~width:20 ~height:10 path);
  let path2 = "/tmp/tp_oracle_image2.png" in
  let oc2 = open_out_bin path2 in
  output_string oc2 png2;
  close_out oc2;
  dump_opt "image_of_uri-nodecode"
    (P.image_of_uri ~theme:dark ~width:20 ~height:10 path2);
  let images : Tui_screens.image_item list =
    [
      { uri = path; mention = Some "@photo.png" };
      { uri = path2; mention = None };
    ]
  in
  dump "image_preview"
    (P.image_preview_image ~theme:dark ~width:100 ~height:40 ~failed:false
       ~index:0 images);
  dump "image_preview-failed"
    (P.image_preview_image ~theme:dark ~width:100 ~height:40 ~failed:true
       ~index:1 images);
  int_s "kitty_image_id" P.kitty_image_id;
  scalar "graphics-kitty"
    (opt_s
       (P.image_preview_graphics ~protocol:Tui_graphics.Kitty ~width:40
          ~height:20 ~failed:false ~index:0 images));
  scalar "graphics-sixel"
    (opt_s
       (P.image_preview_graphics ~protocol:Tui_graphics.Sixel ~width:40
          ~height:20 ~failed:false ~index:0 images));
  scalar "graphics-blocks"
    (opt_s
       (P.image_preview_graphics ~protocol:Tui_graphics.Blocks ~width:40
          ~height:20 ~failed:false ~index:0 images));
  scalar "graphics-default"
    (opt_s
       (P.image_preview_graphics ~width:40 ~height:20 ~failed:false
          ~index:0 images));
  scalar "graphics-failed"
    (opt_s
       (P.image_preview_graphics ~protocol:Tui_graphics.Kitty ~width:40
          ~height:20 ~failed:true ~index:0 images))

let media_video =
  Tui_screens.media_make ~name:"clip.mp4" ~path:"/media/clip.mp4"
    ~id:"v1" ~kind:Tui_screens.Media_video ~mime:"video/mp4"
    "file:///media/clip.mp4"

let media_audio =
  Tui_screens.media_make ~name:"song.mp3" ~path:"/media/song.mp3" ~id:"a1"
    ~kind:Tui_screens.Media_other ~mime:"audio/mpeg"
    "file:///media/song.mp3"

let media_image_item =
  Tui_screens.media_make ~name:"photo.png" ~id:"i1"
    ~kind:Tui_screens.Media_image ~mime:"image/png"
    "/tmp/tp_oracle_image.png"

let () =
  scalar "mime-mp4" (opt_s (Tui_screens.media_mime_of_name "a.mp4"));
  scalar "mime-unknown" (opt_s (Tui_screens.media_mime_of_name "a.xyz"));
  bool_s "media-playable" (Tui_screens.media_is_playable media_video);
  scalar "media-basename" (Tui_screens.media_basename "/a/b/c.mp4");
  scalar "media-name" (Tui_screens.media_name media_video);
  scalar "percent-decode" (Tui_screens.media_percent_decode "a%20b%2Fc");
  scalar "media-path"
    (opt_s
       (Tui_screens.media_path
          (Tui_screens.media_make ~id:"x" ~kind:Tui_screens.Media_video
             ~mime:"video/mp4" "file:///media/my%20clip.mp4")));
  scalar "format-duration" (Tui_screens.media_format_duration 125.0);
  scalar "format-duration-long" (Tui_screens.media_format_duration 3725.0);
  scalar "format-timecode" (Tui_screens.media_format_timecode 125.4);
  bool_s "media-roomy" (Tui_screens.media_roomy ~height:40);
  bool_s "filmstrip" (Tui_screens.media_filmstrip ~height:40 ~count:3);
  scalar "strip"
    (let a, b, c = Tui_screens.media_strip ~width:100 ~count:5 ~index:2 in
     Printf.sprintf "%d,%d,%d" a b c);
  int_s "pip-width" (Tui_screens.media_pip_width ~width:100);
  int_s "pip-video-height"
    (Tui_screens.media_pip_video_height ~width:30 ~height:40 ());
  scalar "pip-place"
    (let x, y =
       Tui_screens.media_pip_place ~width:100 ~height:40 ~pip_width:30
         ~video_height:12 ()
     in
     Printf.sprintf "%d,%d" x y);
  dump "transport-playing"
    (P.media_transport_row ~theme:dark ~bg:blue ~width:60 ~gap:1
       ~playing:true ~position:30.0 ~duration:120.0 ~muted:false
       ~loop:false ~has_audio:true);
  dump "transport-paused"
    (P.media_transport_row ~theme:dark ~bg:blue ~width:60 ~gap:1
       ~playing:false ~position:0.0 ~duration:0.0 ~muted:true ~loop:true
       ~has_audio:false);
  dump "failure-box"
    (P.media_failure_box ~theme:dark ~bg:blue ~width:50 ~height:10
       [ "Playback failed"; "the codec is not supported here" ]);
  let viewer ~index ?(playing = true) ?(info = false) ?(keys = false)
      ?(osd = None) () =
    P.media_viewer_image ~theme:dark ~width:100 ~height:40 ~index ~playing
      ~position:30.0 ~duration:120.0 ~muted:false ~volume:0.8 ~loop:false
      ~info ~keys ~keys_scroll:0 ~osd ~zoom:1.0
      [ media_video; media_audio; media_image_item ]
  in
  dump "viewer-video" (viewer ~index:0 ());
  dump "viewer-audio" (viewer ~index:1 ~playing:false ());
  dump "viewer-image" (viewer ~index:2 ());
  dump "viewer-keys" (viewer ~index:0 ~keys:true ());
  dump "viewer-info" (viewer ~index:0 ~info:true ());
  dump "viewer-osd" (viewer ~index:0 ~osd:(Some "volume 80%") ());
  dump "viewer-narrow"
    (P.media_viewer_image ~theme:dark ~width:50 ~height:20 ~index:0
       ~playing:true ~position:30.0 ~duration:120.0 ~muted:false
       ~volume:0.8 ~loop:false ~info:false ~keys:false ~keys_scroll:0
       ~osd:None ~zoom:1.0 [ media_video ]);
  let pip_x, pip_y, pip_img =
    P.media_pip_image ~theme:dark ~width:100 ~height:40 ~item:media_video
      ~playing:true ~position:30.0 ~duration:120.0 ~muted:false
      ~loop:false ()
  in
  scalar "pip-video-pos" (Printf.sprintf "%d,%d" pip_x pip_y);
  dump "pip-video" pip_img;
  let pip_x, pip_y, pip_img =
    P.media_pip_image ~theme:dark ~width:100 ~height:40 ~item:media_audio
      ~playing:false ~position:0.0 ~duration:200.0 ~muted:true ~loop:true
      ()
  in
  scalar "pip-audio-pos" (Printf.sprintf "%d,%d" pip_x pip_y);
  dump "pip-audio" pip_img;
  dump "styled-paragraph"
    (P.styled_paragraph ~bg:blue ~width:30
       [
         P.span ~bold:true red "bold words ";
         P.span (Tui_theme.rgb 0 128 255) "and a link that wraps around";
       ]);
  scalar "span-tokens"
    (String.concat "|"
       (List.map
          (fun (s, bold, _sp) -> (if bold then "B:" else ":") ^ s)
          (P.span_tokens [ P.span ~bold:true red "two words here" ])));
  dump "scroll-image"
    (P.scroll_image ~bg:blue ~width:20 ~view_height:3 ~offset:1
       (P.vcat_exact ~width:20
          (List.init 6 (fun i ->
               P.text ~width:20 (Printf.sprintf "line %d" i)))));
  dump "gap-rows"
    (P.gap_rows ~bg:(Tui_theme.rgb 5 5 5) ~width:20
       [ P.text ~width:20 "first"; P.text ~width:20 "second" ]);
  dump "legacy-ok-button" (P.legacy_ok_button ~theme:dark);
  dump "help" (P.help_image ~theme:dark ~width:80 ~height:30 "ctrl+p");
  dump "help-legacy"
    (P.help_image ~new_designs:false ~theme:dark ~width:80 ~height:30
       "ctrl+p");
  dump "status"
    (P.status_image ~theme:dark ~width:80 ~height:30
       [
         {
           Tui_dialogs.name = "filesystem";
           status = "connected";
           error = None;
           integration_id = Some "fs";
         };
         {
           Tui_dialogs.name = "github";
           status = "failed";
           error = Some "auth expired";
           integration_id = None;
         };
       ]);
  dump "debug"
    (P.debug_image ~theme:dark ~width:80 ~height:30 ~copied:false
       [
         { Tui_dialogs.label = "version"; value = "1.0.0" };
         { Tui_dialogs.label = "model"; value = "test/model" };
       ]);
  dump "usage-lines"
    (P.usage_image ~theme:dark ~width:80 ~height:30
       [ "OpenCode Go"; "line one"; "line two" ]);
  dump "usage-empty" (P.usage_image ~theme:dark ~width:80 ~height:30 []);
  let shell_view status : Tui_screens.shell_view =
    {
      shell_command = "ls -la /tmp";
      shell_status = status;
      shell_output = Some "total 0\ndrwxr-xr-x 2 user user 40 Jan 1 .";
      shell_omitted = false;
      shell_error = None;
    }
  in
  List.iter
    (fun (name, status) ->
      dump ("shell-" ^ name)
        (P.shell_image ~theme:dark ~width:80 ~height:30 ~copied:None
           (shell_view status)))
    [
      ("running", Tui_screens.Shell_running);
      ("timeout", Tui_screens.Shell_timeout);
      ("killed", Tui_screens.Shell_killed);
      ("exited", Tui_screens.Shell_exited (Some 0));
      ("exited-none", Tui_screens.Shell_exited None);
    ];
  dump "error"
    (P.error_image ~theme:dark ~width:80 ~height:30 ~copied:false
       {
         Tui_screens.error_title = "Something broke";
         source = Some "provider";
         error = "the request failed with a long explanation";
         context = Some "while connecting";
         diagnostic_ref = Some "diag-123";
       });
  let highlights : Tui_screens.highlight list =
    [
      { highlight_title = "New feature"; body = "it does `a thing` now" };
      { highlight_title = "Fix"; body = "the bug is gone" };
    ]
  in
  dump "highlights"
    (P.highlights_image ~theme:dark ~width:80 ~height:30 ~version:"2.0.0"
       highlights);
  dump "highlights-body"
    (P.highlights_body_image ~theme:dark ~width:50 highlights)

let () =
  scalar "go-logo-lines" (String.concat "|" P.go_logo_lines);
  let mixed = P.go_mix (Tui_theme.rgb 0 0 0) (Tui_theme.rgb 255 255 255) 0.5 in
  scalar "go-mix"
    (Printf.sprintf "%d,%d,%d" mixed.Tui_theme.r mixed.g mixed.b);
  scalar "go-ease" (Printf.sprintf "%.6f" (P.go_ease 0.5));
  let pulse =
    P.go_art_pulse ~theme:dark ~width:60 ~height:20 ~time:1.0 30 10
  in
  scalar "go-art-pulse"
    (Printf.sprintf "%d,%d,%d" pulse.Tui_theme.r pulse.g pulse.b);
  let tint, peak, logo_base =
    P.go_logo_tint ~theme:dark ~time:1.0 2 1 4
  in
  scalar "go-logo-tint"
    (Printf.sprintf "%d,%d,%d|%.6f|%d,%d,%d" tint.Tui_theme.r tint.g tint.b
       peak logo_base.Tui_theme.r logo_base.g logo_base.b);
  dump "go-art-row"
    (P.go_art_row ~theme:dark ~width:60 ~height:20 ~time:1.0 ~logo_x:26
       ~logo_y:8 ~text:"OpenCode Go" 10);
  dump "go-upsell"
    (P.go_upsell_image ~theme:dark ~width:100 ~height:40
       ~reset:"resets in 3 days" ());
  dump "go-upsell-selected"
    (P.go_upsell_image ~theme:dark ~width:100 ~height:40 ~selected:"later"
       ~elapsed_ms:0.0 ~animate:false ());
  dump "go-upsell-narrow"
    (P.go_upsell_image ~theme:dark ~width:44 ~height:30 ());
  dump "go-upsell-connect"
    (P.go_upsell_connect_image ~theme:dark ~width:100 ~height:40 ());
  dump "workspace-changes"
    (P.workspace_file_changes_image ~theme:dark ~width:80 ~height:30
       [
         {
           Tui_screens.change_file = "lib/main.ml";
           change_status = "modified";
           change_additions = 12;
           change_deletions = 3;
         };
         {
           Tui_screens.change_file = "lib/new_file.ml";
           change_status = "added";
           change_additions = 40;
           change_deletions = 0;
         };
         {
           Tui_screens.change_file = "lib/old.ml";
           change_status = "deleted";
           change_additions = 0;
           change_deletions = 25;
         };
       ]);
  dump "btw"
    (P.btw_image ~theme:dark ~width:80 ~height:30 ~copied:false
       ~question:"what does this do?" ~answer:"it renders dialogs" ());
  dump "goal"
    (P.goal_image ~theme:dark ~width:80 ~height:30
       {
         Tui_screens.goal_objective = "Ship the port";
         goal_status = Tui_screens.Goal_active;
         goal_reason = Some "half way there";
       });
  dump "goal-complete"
    (P.goal_image ~theme:dark ~width:80 ~height:30
       {
         Tui_screens.goal_objective = "Ship the port";
         goal_status = Tui_screens.Goal_complete;
         goal_reason = None;
       });
  dump "execute"
    (P.execute_image ~theme:dark ~width:80 ~height:30 ~copied:None
       {
         Tui_screens.execute_code = Some "make test";
         execute_output = Some "running\nall green";
         execute_status = "done";
         execute_failed = false;
         execute_completed = true;
       });
  dump "alert"
    (P.alert_image ~theme:dark ~width:80 ~height:30 ~title:"Delete file?"
       ~message:"this cannot be undone" ());
  dump "export-options"
    (P.export_options_image ~theme:dark ~width:80 ~height:30
       {
         Tui_screens.export_format = Tui_screens.Export_markdown;
         export_location = Tui_screens.Export_project;
         export_thinking = true;
         export_tools = false;
         export_sanitize = true;
         export_active = "markdown";
       });
  dump "export-options-legacy"
    (P.export_options_image ~new_designs:false ~theme:dark ~width:80
       ~height:30
       {
         Tui_screens.export_format = Tui_screens.Export_json;
         export_location = Tui_screens.Export_temp;
         export_thinking = false;
         export_tools = true;
         export_sanitize = false;
         export_active = "export";
       });
  dump "export-result"
    (P.export_result_image ~theme:dark ~width:80 ~height:30 ~copied:false
       ~path:"/tmp/out.md" ());
  dump "panel"
    (P.panel_image ~theme:dark ~width:80 ~height:30
       {
         Tui_dialogs.title = "Panel";
         close_label = "esc";
         lines = [ "panel body text"; "muted line" ];
         muted_lines = [ 1 ];
         footer_actions = [ ("close", "esc") ];
         footer_secondary = 1;
         size = Tui_dialog.Medium;
         new_designs = true;
         theme = dark;
         color_enabled = true;
       });
  let item value title category =
    Tui_dialog.make_item ~value ~title ?category ()
  in
  let commands =
    Tui_dialog.create ~kind:Tui_dialog.Commands ~title:"Commands"
      ~title_placeholder:"Search commands"
      [
        item "new" "New session" (Some "Session");
        item "open" "Open file" (Some "File");
        item "save" "Save file" (Some "File");
        Tui_dialog.make_item ~value:"model" ~title:"Switch model"
          ~category:"Model" ~suggested:true ();
      ]
  in
  dump "select-commands"
    (P.select_image ~theme:dark ~width:80 ~height:30 commands);
  dump "select-commands-filter"
    (P.select_image ~theme:dark ~width:80 ~height:30
       { commands with filter = "file" });
  dump "select-commands-nomatch"
    (P.select_image ~theme:dark ~width:80 ~height:30
       { commands with filter = "zzzz" });
  let models =
    Tui_dialog.create ~kind:Tui_dialog.Model ~title:"Select model"
      ~title_placeholder:"Search models" ~current:"m2"
      [
        Tui_dialog.make_item ~value:"m1" ~title:"Model One"
          ~category:"Provider A" ~footer:"*" ();
        Tui_dialog.make_item ~value:"m2" ~title:"Model Two"
          ~category:"Provider A" ~current:true ();
        Tui_dialog.make_item ~value:"m3" ~title:"Model Three"
          ~category:"Provider B" ~description:"fast and cheap" ();
      ]
  in
  dump "select-model" (P.select_image ~theme:dark ~width:80 ~height:30 models);
  dump "select-model-filter"
    (P.select_image ~theme:dark ~width:80 ~height:30
       { models with filter = "three" });
  let settings =
    Tui_dialog.create ~kind:Tui_dialog.Agent ~title:"Settings"
      ~title_placeholder:"Search settings" ~description:"Adjust behaviour"
      ~footer_actions:[ ("toggle", "enter"); ("close", "esc") ]
      ~footer_secondary:1
      [
        Tui_dialog.make_item ~value:"s1" ~title:"Dark mode"
          ~category:"Appearance" ~footer:"on" ();
        Tui_dialog.make_item ~value:"s2" ~title:"Font size"
          ~category:"Appearance" ~footer:"14" ~details:[ "applies now" ]
          ();
      ]
  in
  dump "select-settings"
    (P.select_image ~theme:dark ~width:80 ~height:30 settings);
  dump "select-settings-hover"
    (P.select_image ~theme:dark ~width:80 ~height:30 ~footer_hovered:1
       settings);
  dump "select-empty"
    (P.select_image ~theme:dark ~width:80 ~height:30
       (Tui_dialog.create ~kind:Tui_dialog.Commands ~title:"Empty"
          ~title_placeholder:"Search" []));
  dump "select-search-in-title"
    (P.select_image ~theme:dark ~width:80 ~height:30
       { commands with search_in_title = true; filter = "op" });
  dump "select-narrow"
    (P.select_image ~theme:dark ~width:40 ~height:20 commands);
  dump "select-legacy"
    (P.select_image ~new_designs:false ~theme:dark ~width:80 ~height:30
       commands);
  scalar "visible-options"
    (String.concat ","
       (List.map
          (fun (i : Tui_dialog.item) -> i.value)
          (Tui_dialog.visible_options { commands with filter = "file" })));
  let layout = Tui_dialog.layout ~width:80 ~height:30 commands in
  scalar "dialog-layout"
    (Printf.sprintf "%d,%d,%d,%d" layout.Tui_dialog.box_x layout.box_y
       layout.box_width layout.list_height);
  scalar "footer-cells"
    (String.concat ","
       (List.map
          (fun (a, b, c, d) -> Printf.sprintf "%d,%d,%d,%d" a b c d)
          (Tui_dialog.footer_cells ~new_designs:true ~inset:3 ~box_width:60 ~width:80 ~secondary:1
             [ ("toggle", "enter"); ("close", "esc") ])))

let attempt : Connect.attempt =
  {
    attempt_id = "att-1";
    url = "https://example.com/oauth/authorize?client_id=abc&state=xyz";
    instructions = "Enter the code ABCD-EFGH in your browser";
    notice = Some "This link expires soon";
    mode = `Auto;
    paste = false;
    expires_ms = 1893456000000;
  }

let () =
  let layout = P.prompt_layout ~width:80 ~height:24 () in
  scalar "prompt-layout"
    (Printf.sprintf "%d,%d,%d,%d,%d,%d,%d" layout.P.prompt_box_x
       layout.prompt_box_y layout.prompt_box_width layout.prompt_input_y
       layout.prompt_button_y layout.prompt_button_x
       layout.prompt_button_width);
  dump "prompt-empty"
    (P.prompt_image ~theme:dark ~width:80 ~height:24 ~title:"Name"
       ~placeholder:"Enter name" ~value:"" ~cursor:0 ());
  dump "prompt-value"
    (P.prompt_image ~theme:dark ~width:80 ~height:24 ~title:"Name"
       ~placeholder:"Enter name" ~value:"hello" ~cursor:3 ());
  dump "prompt-busy"
    (P.prompt_image ~busy:true ~theme:dark ~width:80 ~height:24
       ~title:"Name" ~placeholder:"Enter name" ~value:"hello" ~cursor:5 ());
  dump "prompt-description"
    (P.prompt_image
       ~description:(fun ~width ->
         P.paragraph ~fg:dark.Tui_theme.text_feedback_error.base
           ~bg:dark.dialog_background_base ~width "that name is taken")
       ~theme:dark ~width:80 ~height:24 ~title:"Name"
       ~placeholder:"Enter name" ~value:"hello" ~cursor:5 ());
  dump "prompt-hints"
    (P.prompt_image ~hints:[ ("copy link", "tab") ] ~theme:dark ~width:80
       ~height:24 ~title:"Name" ~placeholder:"Enter name" ~value:""
       ~cursor:0 ());
  dump "prompt-legacy"
    (P.prompt_image ~new_designs:false ~theme:dark ~width:80 ~height:24
       ~title:"Name" ~placeholder:"Enter name" ~value:"hello" ~cursor:5 ());
  let cx, cy = P.prompt_cursor ~width:80 ~height:24 ~value:"hello world" ~cursor:5 in
  scalar "prompt-cursor" (Printf.sprintf "%d,%d" cx cy);
  scalar "oauth-code" (opt_s (Connect.oauth_code attempt.instructions));
  scalar "oauth-code-none" (opt_s (Connect.oauth_code "no code here"));
  scalar "copy-action-title" (Connect.copy_action_title attempt);
  scalar "link-rows"
    (String.concat "|" (Connect.link_rows ~terminal_width:80 attempt.url));
  scalar "link-rows-narrow"
    (String.concat "|" (Connect.link_rows ~terminal_width:40 attempt.url));
  dump "connect-link-rows"
    (P.connect_link_rows_image ~theme:dark ~width:54 attempt.url);
  dump "connect-description"
    (P.connect_description_image ~theme:dark ~width:54
       ~instructions:attempt.instructions ?notice:attempt.notice
       ~url:attempt.url ~error:"something failed" ());
  dump "connect-oauth-body"
    (P.connect_oauth_body_image ~theme:dark ~width:54 ~url:attempt.url
       ~instructions:attempt.instructions ?notice:attempt.notice
       ~message:"Waiting for authorization" ());
  let bx, by, bw, fx, fy, widths, ly, rows =
    P.connect_oauth_geometry ~theme:dark ~width:80 ~height:24 ~attempt
      ~message:"Waiting"
  in
  scalar "oauth-geometry"
    (Printf.sprintf "%d,%d,%d,%d,%d,%s,%d,%d" bx by bw fx fy
       (String.concat "," (List.map string_of_int widths))
       ly rows);
  scalar "oauth-footer-at"
    (match
       P.connect_oauth_footer_at ~theme:dark ~width:80 ~height:24 ~attempt
         ~message:"Waiting" ~x:60 ~y:fy
     with
     | None -> "None"
     | Some i -> string_of_int i);
  bool_s "oauth-link-at"
    (P.connect_oauth_link_at ~theme:dark ~width:80 ~height:24 ~attempt
       ~message:"Waiting" ~x:20 ~y:ly);
  dump "connect-oauth-view"
    (P.connect_oauth_view_image ~theme:dark ~width:80 ~height:24
       ~title:"Connect" ~url:attempt.url
       ~instructions:attempt.instructions ?notice:attempt.notice
       ~message:"Waiting for authorization" ~copy_title:"copy code"
       ~can_copy:true ~can_open:true ());
  dump "connect-command-view"
    (P.connect_command_view_image ~theme:dark ~width:80 ~height:24
       ~title:"Run command" ~output:"line one\nline two"
       ~message:"press enter to continue" ());
  dump "connect-key"
    (P.connect_key_image ~theme:dark ~width:80 ~height:24
       ~title:"API key for Provider" ~value:"" ~cursor:0 ());
  dump "connect-key-error"
    (P.connect_key_image ~theme:dark ~width:80 ~height:24
       ~title:"API key for Provider" ~error:"invalid key" ~value:"sk-123"
       ~cursor:6 ());
  dump "connect-oauth-code"
    (P.connect_oauth_code_image ~theme:dark ~width:80 ~height:24
       ~title:"Connect" ~attempt ~value:"" ~cursor:0 ());
  dump "connect-oauth-paste"
    (P.connect_oauth_paste_image ~theme:dark ~width:80 ~height:24
       ~title:"Connect" ~attempt ~value:"" ~cursor:0 ());
  dump "connect-rename"
    (P.connect_rename_image ~theme:dark ~width:80 ~height:24 ~value:"work"
       ~cursor:4 ());
  dump "connect-form-text"
    (P.connect_form_text_image ~theme:dark ~width:80 ~height:24
       ~title:"Question" ~placeholder:"Your answer"
       ~description:"Pick carefully" ~error:"required" ~value:"" ~cursor:0
       ());
  dump "connect-string-choice"
    (P.connect_string_choice_image ~theme:dark ~width:80 ~height:30
       ~title:"Choose"
       ~rows:[ ("Option A", Some "the first one"); ("Option B", None) ]
       ~selected:0 ~editing:false ~value:"" ~required:true ());
  dump "connect-string-choice-editing"
    (P.connect_string_choice_image ~theme:dark ~width:80 ~height:30
       ~title:"Choose" ~rows:[ ("Option A", None) ] ~selected:1
       ~editing:true ~value:"custom" ~required:false ());
  dump "usage-view-loading"
    (P.usage_view_image ~theme:dark ~width:80 ~height:30
       Tui_dialogs.Usage_loading_view);
  dump "usage-view-signed-out"
    (P.usage_view_image ~theme:dark ~width:80 ~height:30
       Tui_dialogs.Usage_signed_out_view);
  dump "usage-view-limits"
    (P.usage_view_image ~theme:dark ~width:80 ~height:30
       (Tui_dialogs.Usage_limits_view
          {
            description = "Workspace limits";
            rows =
              [
                {
                  Tui_dialogs.usage_value = "m1";
                  usage_title = "Model One";
                  usage_category = Some "Provider A";
                  usage_description = Some "$10 left";
                  usage_footer = Some "*";
                  usage_footer_danger = false;
                  usage_footer_selected_only = true;
                };
                {
                  Tui_dialogs.usage_value = "m2";
                  usage_title = "Model Two";
                  usage_category = Some "Provider B";
                  usage_description = None;
                  usage_footer = None;
                  usage_footer_danger = true;
                  usage_footer_selected_only = false;
                };
              ];
          }));
  dump "usage-view-lines"
    (P.usage_view_image ~theme:dark ~width:80 ~height:30
       (Tui_dialogs.Usage_lines_view [ "alpha"; "beta" ]));
  dump "usage-model"
    (P.usage_model_image ~theme:dark ~width:80 ~height:30
       {
         Tui_dialogs.model_name = "Model One";
         left = Some "$10.00";
         resets = Some "in 3 days";
         short = false;
         reached = false;
         limits =
           [
             ("$5.00", "$15.00", "workspace monthly");
             ("$1.00", "$5.00", "per user");
           ];
       });
  dump "usage-model-none"
    (P.usage_model_image ~theme:dark ~width:80 ~height:30
       {
         Tui_dialogs.model_name = "Model Two";
         left = None;
         resets = None;
         short = false;
         reached = false;
         limits = [];
       });
  dump "usage-model-reached"
    (P.usage_model_image ~theme:dark ~width:80 ~height:30
       {
         Tui_dialogs.model_name = "Model Three";
         left = Some "$0.00";
         resets = Some "tomorrow";
         short = true;
         reached = true;
         limits = [ ("$15.00", "$15.00", "workspace monthly") ];
       })
