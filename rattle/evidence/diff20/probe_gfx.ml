(* Probe for tui_graphics oracle semantics (slice20). *)
module G = Tui_graphics

let hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b

let show label s =
  if String.length s <= 220 then Printf.printf "%s len=%d hex=%s\n" label (String.length s) (hex s)
  else
    Printf.printf "%s len=%d md5=%s head=%s tail=%s\n" label (String.length s)
      (Digest.to_hex (Digest.string s))
      (hex (String.sub s 0 60))
      (hex (String.sub s (String.length s - 60) 60))

(* headers of each kitty chunk: text between ESC_G and ';' *)
let kitty_headers s =
  let n = String.length s in
  let rec go i acc =
    if i + 2 >= n then List.rev acc
    else if s.[i] = '\x1b' && s.[i + 1] = '_' && s.[i + 2] = 'G' then begin
      let j = ref (i + 3) in
      while !j < n && s.[!j] <> ';' do incr j done;
      go (!j + 1) (String.sub s (i + 3) (!j - i - 3) :: acc)
    end
    else go (i + 1) acc
  in
  String.concat " | " (go 0 [])

let env_case label assoc =
  let consulted = ref [] in
  let getenv name =
    consulted := name :: !consulted;
    List.assoc_opt name assoc
  in
  let p = G.protocol_of_env getenv in
  Printf.printf "env %s -> %s fps=%d consulted=[%s]\n" label
    (G.protocol_name p) (G.thumbnail_fps p)
    (String.concat "," (List.rev !consulted))

let () =
  List.iter
    (fun p ->
      Printf.printf "proto %s fps=%d\n" (G.protocol_name p) (G.thumbnail_fps p))
    [ G.Kitty; G.Sixel; G.Blocks ];
  (* ---- protocol_of_env ---- *)
  env_case "empty" [];
  env_case "term-empty" [ ("TERM", "") ];
  env_case "xterm" [ ("TERM", "xterm-256color") ];
  env_case "tmux" [ ("TERM", "tmux-256color") ];
  env_case "screen" [ ("TERM", "screen.xterm-256color") ];
  env_case "TMUX-upper" [ ("TERM", "TMUX-256COLOR") ];
  env_case "Screen-mixed" [ ("TERM", "xterm-Screen") ];
  env_case "tmux+kittyid" [ ("TERM", "tmux"); ("KITTY_WINDOW_ID", "1") ];
  env_case "screen+wezterm-prog" [ ("TERM", "screen"); ("TERM_PROGRAM", "WezTerm") ];
  env_case "tmux-substring" [ ("TERM", "xtmuxx") ];
  env_case "screen-substring" [ ("TERM", "fullscreen") ];
  env_case "kittyid" [ ("KITTY_WINDOW_ID", "1") ];
  env_case "kittyid-empty" [ ("KITTY_WINDOW_ID", "") ];
  env_case "kittyid-space" [ ("KITTY_WINDOW_ID", " ") ];
  env_case "kittyid-0" [ ("KITTY_WINDOW_ID", "0") ];
  env_case "kitty-term" [ ("TERM", "xterm-kitty") ];
  env_case "KITTY-term-upper" [ ("TERM", "XTERM-KITTY") ];
  env_case "ghostty-term" [ ("TERM", "xterm-ghostty") ];
  env_case "ghostty-prog" [ ("TERM_PROGRAM", "ghostty") ];
  env_case "Ghostty-prog-case" [ ("TERM_PROGRAM", "Ghostty") ];
  env_case "ghostty-prog-suffix" [ ("TERM_PROGRAM", "ghostty.app") ];
  env_case "ghostty-prog-prefix" [ ("TERM_PROGRAM", "xghostty") ];
  env_case "wezterm-prog" [ ("TERM_PROGRAM", "WezTerm") ];
  env_case "wezterm-prog-upper" [ ("TERM_PROGRAM", "WEZTERM") ];
  env_case "wezterm-prog-suffix" [ ("TERM_PROGRAM", "wezterm-foo") ];
  env_case "wezterm-term-only" [ ("TERM", "wezterm") ];
  env_case "wezterm-pane" [ ("WEZTERM_PANE", "3") ];
  env_case "wezterm-pane-empty" [ ("WEZTERM_PANE", "") ];
  env_case "konsole-term" [ ("TERM", "konsole-256color") ];
  env_case "KONSOLE-upper" [ ("TERM", "KONSOLE") ];
  env_case "konsole-prog-only" [ ("TERM_PROGRAM", "konsole") ];
  env_case "warp-prog" [ ("TERM_PROGRAM", "WarpTerminal") ];
  env_case "warp-prog-lower" [ ("TERM_PROGRAM", "warpterminal") ];
  env_case "warp-prog-short" [ ("TERM_PROGRAM", "warp") ];
  env_case "warp-term" [ ("TERM", "warpterminal") ];
  env_case "foot" [ ("TERM", "foot-extra") ];
  env_case "FOOT-upper" [ ("TERM", "FOOT") ];
  env_case "mlterm" [ ("TERM", "mlterm-256color") ];
  env_case "contour" [ ("TERM", "contour") ];
  env_case "rio" [ ("TERM", "rio") ];
  env_case "rio-substring-prior" [ ("TERM", "prior") ];
  env_case "sixel-term" [ ("TERM", "xterm-sixel") ];
  env_case "SIXEL-term-upper" [ ("TERM", "XTERM-SIXEL") ];
  env_case "SIXEL-env" [ ("SIXEL", "1") ];
  env_case "SIXEL-env-empty" [ ("SIXEL", "") ];
  env_case "SIXEL-env-0" [ ("SIXEL", "0") ];
  env_case "foot-prog-only" [ ("TERM_PROGRAM", "foot") ];
  (* priorities *)
  env_case "kittyid+foot" [ ("TERM", "foot"); ("KITTY_WINDOW_ID", "1") ];
  env_case "wezterm-prog+foot" [ ("TERM", "foot"); ("TERM_PROGRAM", "WezTerm") ];
  env_case "konsole+sixelterm" [ ("TERM", "konsole-sixel") ];
  env_case "foot+SIXELenv" [ ("TERM", "foot"); ("SIXEL", "1") ];
  env_case "ghosttyterm+foot" [ ("TERM", "foot-ghostty") ];
  env_case "warp+foot" [ ("TERM", "foot"); ("TERM_PROGRAM", "WarpTerminal") ];
  env_case "kittyempty+foot" [ ("TERM", "foot"); ("KITTY_WINDOW_ID", ""); ("WEZTERM_PANE", "") ];
  env_case "kittyempty+wezterm-pane" [ ("KITTY_WINDOW_ID", ""); ("WEZTERM_PANE", "1") ];
  env_case "tmux+foot+SIXEL" [ ("TERM", "tmux-foot"); ("SIXEL", "1") ];
  (* consultation short-circuit pins *)
  env_case "consult-kittyid-hit" [ ("TERM", "foot"); ("KITTY_WINDOW_ID", "1"); ("WEZTERM_PANE", "1"); ("SIXEL", "1") ];
  env_case "consult-kittyterm" [ ("TERM", "xterm-kitty"); ("WEZTERM_PANE", "1"); ("SIXEL", "1") ];
  env_case "consult-ghosttyprog" [ ("TERM_PROGRAM", "ghostty"); ("WEZTERM_PANE", "1") ];
  env_case "consult-weztermpane" [ ("WEZTERM_PANE", "1"); ("SIXEL", "1") ];
  env_case "consult-konsole" [ ("TERM", "konsole"); ("SIXEL", "1") ];
  env_case "consult-foot" [ ("TERM", "foot"); ("SIXEL", "1") ];
  env_case "consult-all-miss" [ ("TERM", "xterm"); ("TERM_PROGRAM", "vscode") ];
  env_case "consult-tmux-stop" [ ("TERM", "tmux"); ("KITTY_WINDOW_ID", "1"); ("WEZTERM_PANE", "1"); ("SIXEL", "1") ];
  (* non-ascii / control bytes in TERM *)
  env_case "term-nonascii-kitty" [ ("TERM", "\195\169KITTY") ];
  env_case "term-nul-kitty" [ ("TERM", "x\x00kitty") ];
  (* ---- base64 ---- *)
  for n = 0 to 8 do
    let s = String.init n (fun i -> Char.chr ((i * 37 + 11) land 255)) in
    show (Printf.sprintf "b64_len%d" n) (G.base64_encode s)
  done;
  show "b64_abc" (G.base64_encode "abc");
  show "b64_ab" (G.base64_encode "ab");
  show "b64_a" (G.base64_encode "a");
  show "b64_zeros3" (G.base64_encode "\x00\x00\x00");
  show "b64_ff3" (G.base64_encode "\xff\xff\xff");
  show "b64_ff1" (G.base64_encode "\xff");
  show "b64_ff2" (G.base64_encode "\xff\xff");
  show "b64_all256" (G.base64_encode (String.init 256 Char.chr));
  (* ---- kitty ---- *)
  show "kitty_empty" (G.kitty_encode ~id:1 ~width:2 ~height:3 ~cols:4 ~rows:5 "");
  show "kitty_1px" (G.kitty_encode ~id:1 ~width:1 ~height:1 ~cols:1 ~rows:1 "\xff\x00\x00\xff");
  show "kitty_neg" (G.kitty_encode ~id:(-7) ~width:(-2) ~height:0 ~cols:(-1) ~rows:99 "abc");
  show "kitty_maxint" (G.kitty_encode ~id:max_int ~width:max_int ~height:min_int ~cols:0 ~rows:(-1) "a");
  show "kitty_delete_1" (G.kitty_delete ~id:1);
  show "kitty_delete_neg" (G.kitty_delete ~id:(-42));
  show "kitty_delete_0" (G.kitty_delete ~id:0);
  show "kitty_delete_max" (G.kitty_delete ~id:max_int);
  show "kitty_delete_min" (G.kitty_delete ~id:min_int);
  List.iter
    (fun n ->
      let pixels = String.init n (fun i -> Char.chr ((i * 31 + 7) land 255)) in
      let out = G.kitty_encode ~id:9 ~width:10 ~height:20 ~cols:3 ~rows:4 pixels in
      Printf.printf "kitty_n%d payload=%d headers=[%s] " n
        (String.length (G.base64_encode pixels)) (kitty_headers out);
      show "out" out)
    [ 3071; 3072; 3073; 6144; 6145; 9216 ];
  (* ---- cube ---- *)
  Printf.printf "cube_levels %s\n"
    (String.concat "," (List.map string_of_int (Array.to_list G.cube_levels)));
  List.iter
    (fun v ->
      Printf.printf "cube v=%d r=%d g=%d b=%d\n" v (G.cube_index v 0 0)
        (G.cube_index 0 v 0) (G.cube_index 0 0 v))
    [ -1000; -255; -26; -25; -1; 0; 1; 24; 25; 26; 27; 50; 51; 52; 75; 76; 77;
      78; 101; 102; 103; 126; 127; 128; 152; 153; 154; 177; 178; 179; 180;
      203; 204; 205; 228; 229; 230; 231; 254; 255; 256; 1000; max_int; min_int ];
  Printf.printf "cube combos %d %d %d %d %d\n" (G.cube_index 255 255 255)
    (G.cube_index 255 0 0) (G.cube_index 0 255 0) (G.cube_index 0 0 255)
    (G.cube_index 128 128 128);
  (* ---- palette ---- *)
  show "palette" (G.sixel_palette ());
  (* ---- sixel ---- *)
  let px r g b a = String.init 4 (fun i -> Char.chr [| r; g; b; a |].(i)) in
  let red = px 255 0 0 255 and blue = px 0 0 255 255 and transp = px 255 0 0 0 in
  let cat = String.concat "" in
  show "sixel_0x0" (G.sixel_encode ~width:0 ~height:0 red);
  show "sixel_0x5" (G.sixel_encode ~width:0 ~height:5 red);
  show "sixel_5x0" (G.sixel_encode ~width:5 ~height:0 red);
  show "sixel_negw" (G.sixel_encode ~width:(-3) ~height:5 red);
  show "sixel_negh" (G.sixel_encode ~width:3 ~height:(-5) red);
  show "sixel_1x1_red" (G.sixel_encode ~width:1 ~height:1 red);
  show "sixel_1x1_a127" (G.sixel_encode ~width:1 ~height:1 (px 255 0 0 127));
  show "sixel_1x1_a128" (G.sixel_encode ~width:1 ~height:1 (px 255 0 0 128));
  show "sixel_1x1_a0" (G.sixel_encode ~width:1 ~height:1 transp);
  show "sixel_1x1_empty" (G.sixel_encode ~width:1 ~height:1 "");
  show "sixel_1x1_trunc1" (G.sixel_encode ~width:1 ~height:1 "\xff");
  show "sixel_1x1_trunc3" (G.sixel_encode ~width:1 ~height:1 "\xff\x00\x00");
  show "sixel_2x1_trunc7" (G.sixel_encode ~width:2 ~height:1 (red ^ "\x00\x00\xff"));
  show "sixel_2x1_full8" (G.sixel_encode ~width:2 ~height:1 (red ^ blue));
  show "sixel_2x1_blue_red" (G.sixel_encode ~width:2 ~height:1 (blue ^ red));
  show "sixel_1x1_extra" (G.sixel_encode ~width:1 ~height:1 (red ^ blue ^ blue));
  show "sixel_run3" (G.sixel_encode ~width:3 ~height:1 (cat [ red; red; red ]));
  show "sixel_run4" (G.sixel_encode ~width:4 ~height:1 (cat [ red; red; red; red ]));
  show "sixel_run5" (G.sixel_encode ~width:5 ~height:1 (String.make 20 '\x00' |> fun _ -> cat (List.init 5 (fun _ -> red))));
  show "sixel_run10" (G.sixel_encode ~width:10 ~height:1 (cat (List.init 10 (fun _ -> red))));
  show "sixel_lead_transp1" (G.sixel_encode ~width:2 ~height:1 (transp ^ red));
  show "sixel_lead_transp3" (G.sixel_encode ~width:4 ~height:1 (cat [ transp; transp; transp; red ]));
  show "sixel_lead_transp4" (G.sixel_encode ~width:5 ~height:1 (cat [ transp; transp; transp; transp; red ]));
  show "sixel_trail_transp1" (G.sixel_encode ~width:2 ~height:1 (red ^ transp));
  show "sixel_trail_transp4" (G.sixel_encode ~width:5 ~height:1 (cat [ red; transp; transp; transp; transp ]));
  show "sixel_mid_transp1" (G.sixel_encode ~width:3 ~height:1 (cat [ red; transp; red ]));
  show "sixel_mid_transp3" (G.sixel_encode ~width:5 ~height:1 (cat [ red; transp; transp; transp; red ]));
  show "sixel_mid_transp4" (G.sixel_encode ~width:6 ~height:1 (cat [ red; transp; transp; transp; transp; red ]));
  show "sixel_all_transp_3x7" (G.sixel_encode ~width:3 ~height:7 (cat (List.init 21 (fun _ -> transp))));
  show "sixel_all_transp_1x13" (G.sixel_encode ~width:1 ~height:13 (cat (List.init 13 (fun _ -> transp))));
  (* bands: pixel only at given rows, width 1 *)
  let col rows h =
    cat (List.init h (fun y -> if List.mem y rows then red else transp))
  in
  show "sixel_row0_h6" (G.sixel_encode ~width:1 ~height:6 (col [ 0 ] 6));
  show "sixel_row5_h6" (G.sixel_encode ~width:1 ~height:6 (col [ 5 ] 6));
  show "sixel_allrows_h6" (G.sixel_encode ~width:1 ~height:6 (col [ 0; 1; 2; 3; 4; 5 ] 6));
  show "sixel_rows02_h6" (G.sixel_encode ~width:1 ~height:6 (col [ 0; 2 ] 6));
  show "sixel_row6_h7" (G.sixel_encode ~width:1 ~height:7 (col [ 6 ] 7));
  show "sixel_rows06_h7" (G.sixel_encode ~width:1 ~height:7 (col [ 0; 6 ] 7));
  show "sixel_rows0_12_h13" (G.sixel_encode ~width:1 ~height:13 (col [ 0; 12 ] 13));
  show "sixel_rows6_h13" (G.sixel_encode ~width:1 ~height:13 (col [ 6 ] 13));
  show "sixel_full_2x12" (G.sixel_encode ~width:2 ~height:12 (cat (List.init 24 (fun _ -> red))));
  show "sixel_2color_2bands"
    (G.sixel_encode ~width:2 ~height:7
       (cat ([ blue; red ] @ List.init 10 (fun _ -> transp) @ [ red; blue ])));
  (* quantization through sixel: 25 vs 26 red channel *)
  show "sixel_q25" (G.sixel_encode ~width:1 ~height:1 (px 25 76 229 255));
  show "sixel_q26" (G.sixel_encode ~width:1 ~height:1 (px 26 77 230 255));
  (* truncated in second band *)
  show "sixel_trunc_band2" (G.sixel_encode ~width:1 ~height:7 red);
  (* negative dims in raster never emitted; large-ish dims header *)
  show "sixel_100x1_red" (G.sixel_encode ~width:100 ~height:1 (cat (List.init 100 (fun _ -> red))));
  (* Buffer.create negative capacity behaviour (capacity only) *)
  (try
     let _ = Buffer.create (-1) in
     Printf.printf "buffer_create_neg ok\n"
   with Invalid_argument msg -> Printf.printf "buffer_create_neg Invalid_argument(%s)\n" msg)
