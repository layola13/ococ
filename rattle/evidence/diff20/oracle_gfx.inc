(* tui_graphics: scenario fragment, assumes hex/p/po/pj.
   Output lines prefixed gfx_, mirroring rattle_gfx.inc.
   Large payloads (kitty chunks, sixel palette) are full
   hex via p. Env cases record consulted getenv names in
   order, pinning short-circuit consultation. *)
let gfx_run () =
  let module G = Tui_graphics in
  let env label assoc =
    let consulted = ref [] in
    let getenv name =
      consulted := name :: !consulted;
      List.assoc_opt name assoc
    in
    let proto = G.protocol_of_env getenv in
    p ("gfx_env_" ^ label)
      (G.protocol_name proto ^ "|" ^ string_of_int (G.thumbnail_fps proto)
       ^ "|" ^ String.concat "," (List.rev !consulted))
  in
  let px r g b a = String.init 4 (fun i -> Char.chr [| r; g; b; a |].(i)) in
  let red = px 255 0 0 255 in
  let blue = px 0 0 255 255 in
  let transp = px 255 0 0 0 in
  let cat = String.concat "" in
  let rep n s = cat (List.init n (fun _ -> s)) in
  let pat n = String.init n (fun i -> Char.chr ((i * 31 + 7) land 255)) in
  let col rows h =
    cat (List.init h (fun y -> if List.mem y rows then red else transp))
  in
  p "gfx_proto_kitty" (G.protocol_name G.Kitty ^ "|" ^ string_of_int (G.thumbnail_fps G.Kitty));
  p "gfx_proto_sixel" (G.protocol_name G.Sixel ^ "|" ^ string_of_int (G.thumbnail_fps G.Sixel));
  p "gfx_proto_blocks" (G.protocol_name G.Blocks ^ "|" ^ string_of_int (G.thumbnail_fps G.Blocks));
  env "empty" [];
  env "term_empty" [("TERM", "")];
  env "xterm" [("TERM", "xterm-256color")];
  env "tmux" [("TERM", "tmux-256color")];
  env "screen" [("TERM", "screen.xterm-256color")];
  env "tmux_upper" [("TERM", "TMUX-256COLOR")];
  env "screen_mixed" [("TERM", "xterm-Screen")];
  env "tmux_kittyid" [("TERM", "tmux"); ("KITTY_WINDOW_ID", "1")];
  env "screen_wezterm_prog" [("TERM", "screen"); ("TERM_PROGRAM", "WezTerm")];
  env "tmux_substring" [("TERM", "xtmuxx")];
  env "screen_substring" [("TERM", "fullscreen")];
  env "kittyid" [("KITTY_WINDOW_ID", "1")];
  env "kittyid_empty" [("KITTY_WINDOW_ID", "")];
  env "kittyid_space" [("KITTY_WINDOW_ID", " ")];
  env "kittyid_0" [("KITTY_WINDOW_ID", "0")];
  env "kitty_term" [("TERM", "xterm-kitty")];
  env "kitty_term_upper" [("TERM", "XTERM-KITTY")];
  env "ghostty_term" [("TERM", "xterm-ghostty")];
  env "ghostty_prog" [("TERM_PROGRAM", "ghostty")];
  env "ghostty_prog_case" [("TERM_PROGRAM", "Ghostty")];
  env "ghostty_prog_suffix" [("TERM_PROGRAM", "ghostty.app")];
  env "ghostty_prog_prefix" [("TERM_PROGRAM", "xghostty")];
  env "wezterm_prog" [("TERM_PROGRAM", "WezTerm")];
  env "wezterm_prog_upper" [("TERM_PROGRAM", "WEZTERM")];
  env "wezterm_prog_suffix" [("TERM_PROGRAM", "wezterm-foo")];
  env "wezterm_term_only" [("TERM", "wezterm")];
  env "wezterm_pane" [("WEZTERM_PANE", "3")];
  env "wezterm_pane_empty" [("WEZTERM_PANE", "")];
  env "konsole_term" [("TERM", "konsole-256color")];
  env "konsole_upper" [("TERM", "KONSOLE")];
  env "konsole_prog_only" [("TERM_PROGRAM", "konsole")];
  env "warp_prog" [("TERM_PROGRAM", "WarpTerminal")];
  env "warp_prog_lower" [("TERM_PROGRAM", "warpterminal")];
  env "warp_prog_short" [("TERM_PROGRAM", "warp")];
  env "warp_term" [("TERM", "warpterminal")];
  env "foot" [("TERM", "foot-extra")];
  env "foot_upper" [("TERM", "FOOT")];
  env "mlterm" [("TERM", "mlterm-256color")];
  env "contour" [("TERM", "contour")];
  env "rio" [("TERM", "rio")];
  env "rio_substring_prior" [("TERM", "prior")];
  env "sixel_term" [("TERM", "xterm-sixel")];
  env "sixel_term_upper" [("TERM", "XTERM-SIXEL")];
  env "sixel_env" [("SIXEL", "1")];
  env "sixel_env_empty" [("SIXEL", "")];
  env "sixel_env_0" [("SIXEL", "0")];
  env "foot_prog_only" [("TERM_PROGRAM", "foot")];
  env "kittyid_foot" [("TERM", "foot"); ("KITTY_WINDOW_ID", "1")];
  env "wezterm_prog_foot" [("TERM", "foot"); ("TERM_PROGRAM", "WezTerm")];
  env "konsole_sixelterm" [("TERM", "konsole-sixel")];
  env "foot_sixelenv" [("TERM", "foot"); ("SIXEL", "1")];
  env "ghosttyterm_foot" [("TERM", "foot-ghostty")];
  env "warp_foot" [("TERM", "foot"); ("TERM_PROGRAM", "WarpTerminal")];
  env "kittyempty_foot" [("TERM", "foot"); ("KITTY_WINDOW_ID", ""); ("WEZTERM_PANE", "")];
  env "kittyempty_wezterm_pane" [("KITTY_WINDOW_ID", ""); ("WEZTERM_PANE", "1")];
  env "tmux_foot_sixel" [("TERM", "tmux-foot"); ("SIXEL", "1")];
  env "consult_kittyid_hit" [("TERM", "foot"); ("KITTY_WINDOW_ID", "1"); ("WEZTERM_PANE", "1"); ("SIXEL", "1")];
  env "consult_kittyterm" [("TERM", "xterm-kitty"); ("WEZTERM_PANE", "1"); ("SIXEL", "1")];
  env "consult_ghosttyprog" [("TERM_PROGRAM", "ghostty"); ("WEZTERM_PANE", "1")];
  env "consult_weztermpane" [("WEZTERM_PANE", "1"); ("SIXEL", "1")];
  env "consult_konsole" [("TERM", "konsole"); ("SIXEL", "1")];
  env "consult_foot" [("TERM", "foot"); ("SIXEL", "1")];
  env "consult_all_miss" [("TERM", "xterm"); ("TERM_PROGRAM", "vscode")];
  env "consult_tmux_stop" [("TERM", "tmux"); ("KITTY_WINDOW_ID", "1"); ("WEZTERM_PANE", "1"); ("SIXEL", "1")];
  env "term_nonascii_kitty" [ ("TERM", "\195\169KITTY") ];
  env "term_nul_kitty" [ ("TERM", "x\x00kitty") ];
  p "gfx_b64_len0" (G.base64_encode (String.init 0 (fun i -> Char.chr ((i * 37 + 11) land 255))));
  p "gfx_b64_len1" (G.base64_encode (String.init 1 (fun i -> Char.chr ((i * 37 + 11) land 255))));
  p "gfx_b64_len2" (G.base64_encode (String.init 2 (fun i -> Char.chr ((i * 37 + 11) land 255))));
  p "gfx_b64_len3" (G.base64_encode (String.init 3 (fun i -> Char.chr ((i * 37 + 11) land 255))));
  p "gfx_b64_len4" (G.base64_encode (String.init 4 (fun i -> Char.chr ((i * 37 + 11) land 255))));
  p "gfx_b64_len5" (G.base64_encode (String.init 5 (fun i -> Char.chr ((i * 37 + 11) land 255))));
  p "gfx_b64_len6" (G.base64_encode (String.init 6 (fun i -> Char.chr ((i * 37 + 11) land 255))));
  p "gfx_b64_len7" (G.base64_encode (String.init 7 (fun i -> Char.chr ((i * 37 + 11) land 255))));
  p "gfx_b64_len8" (G.base64_encode (String.init 8 (fun i -> Char.chr ((i * 37 + 11) land 255))));
  p "gfx_b64_abc" (G.base64_encode "abc");
  p "gfx_b64_ab" (G.base64_encode "ab");
  p "gfx_b64_a" (G.base64_encode "a");
  p "gfx_b64_zeros3" (G.base64_encode "\x00\x00\x00");
  p "gfx_b64_ff3" (G.base64_encode "\xff\xff\xff");
  p "gfx_b64_ff1" (G.base64_encode "\xff");
  p "gfx_b64_ff2" (G.base64_encode "\xff\xff");
  p "gfx_b64_all256" (G.base64_encode (String.init 256 Char.chr));
  p "gfx_b64_pat100" (G.base64_encode (pat 100));
  p "gfx_kitty_empty" (G.kitty_encode ~id:1 ~width:2 ~height:3 ~cols:4 ~rows:5 "");
  p "gfx_kitty_1px" (G.kitty_encode ~id:1 ~width:1 ~height:1 ~cols:1 ~rows:1 "\xff\x00\x00\xff");
  p "gfx_kitty_neg" (G.kitty_encode ~id:(-7) ~width:(-2) ~height:0 ~cols:(-1) ~rows:99 "abc");
  p "gfx_kitty_maxmin" (G.kitty_encode ~id:max_int ~width:max_int ~height:min_int ~cols:0 ~rows:(-1) "a");
  p "gfx_kitty_pat3071" (G.kitty_encode ~id:9 ~width:10 ~height:20 ~cols:3 ~rows:4 (pat 3071));
  p "gfx_kitty_pat3072" (G.kitty_encode ~id:9 ~width:10 ~height:20 ~cols:3 ~rows:4 (pat 3072));
  p "gfx_kitty_pat3073" (G.kitty_encode ~id:9 ~width:10 ~height:20 ~cols:3 ~rows:4 (pat 3073));
  p "gfx_kitty_pat6144" (G.kitty_encode ~id:9 ~width:10 ~height:20 ~cols:3 ~rows:4 (pat 6144));
  p "gfx_kitty_pat6145" (G.kitty_encode ~id:9 ~width:10 ~height:20 ~cols:3 ~rows:4 (pat 6145));
  p "gfx_kitty_delete_1" (G.kitty_delete ~id:1);
  p "gfx_kitty_delete_neg" (G.kitty_delete ~id:(-42));
  p "gfx_kitty_delete_0" (G.kitty_delete ~id:0);
  p "gfx_kitty_delete_max" (G.kitty_delete ~id:max_int);
  p "gfx_kitty_delete_min" (G.kitty_delete ~id:min_int);
  p "gfx_cube_levels" (String.concat "," (List.map string_of_int (Array.to_list G.cube_levels)));
  p "gfx_cube_-1000" (Printf.sprintf "%d,%d,%d" (G.cube_index (-1000) 0 0) (G.cube_index 0 (-1000) 0) (G.cube_index 0 0 (-1000)));
  p "gfx_cube_-255" (Printf.sprintf "%d,%d,%d" (G.cube_index (-255) 0 0) (G.cube_index 0 (-255) 0) (G.cube_index 0 0 (-255)));
  p "gfx_cube_-26" (Printf.sprintf "%d,%d,%d" (G.cube_index (-26) 0 0) (G.cube_index 0 (-26) 0) (G.cube_index 0 0 (-26)));
  p "gfx_cube_-25" (Printf.sprintf "%d,%d,%d" (G.cube_index (-25) 0 0) (G.cube_index 0 (-25) 0) (G.cube_index 0 0 (-25)));
  p "gfx_cube_-1" (Printf.sprintf "%d,%d,%d" (G.cube_index (-1) 0 0) (G.cube_index 0 (-1) 0) (G.cube_index 0 0 (-1)));
  p "gfx_cube_0" (Printf.sprintf "%d,%d,%d" (G.cube_index 0 0 0) (G.cube_index 0 0 0) (G.cube_index 0 0 0));
  p "gfx_cube_1" (Printf.sprintf "%d,%d,%d" (G.cube_index 1 0 0) (G.cube_index 0 1 0) (G.cube_index 0 0 1));
  p "gfx_cube_24" (Printf.sprintf "%d,%d,%d" (G.cube_index 24 0 0) (G.cube_index 0 24 0) (G.cube_index 0 0 24));
  p "gfx_cube_25" (Printf.sprintf "%d,%d,%d" (G.cube_index 25 0 0) (G.cube_index 0 25 0) (G.cube_index 0 0 25));
  p "gfx_cube_26" (Printf.sprintf "%d,%d,%d" (G.cube_index 26 0 0) (G.cube_index 0 26 0) (G.cube_index 0 0 26));
  p "gfx_cube_27" (Printf.sprintf "%d,%d,%d" (G.cube_index 27 0 0) (G.cube_index 0 27 0) (G.cube_index 0 0 27));
  p "gfx_cube_50" (Printf.sprintf "%d,%d,%d" (G.cube_index 50 0 0) (G.cube_index 0 50 0) (G.cube_index 0 0 50));
  p "gfx_cube_51" (Printf.sprintf "%d,%d,%d" (G.cube_index 51 0 0) (G.cube_index 0 51 0) (G.cube_index 0 0 51));
  p "gfx_cube_52" (Printf.sprintf "%d,%d,%d" (G.cube_index 52 0 0) (G.cube_index 0 52 0) (G.cube_index 0 0 52));
  p "gfx_cube_75" (Printf.sprintf "%d,%d,%d" (G.cube_index 75 0 0) (G.cube_index 0 75 0) (G.cube_index 0 0 75));
  p "gfx_cube_76" (Printf.sprintf "%d,%d,%d" (G.cube_index 76 0 0) (G.cube_index 0 76 0) (G.cube_index 0 0 76));
  p "gfx_cube_77" (Printf.sprintf "%d,%d,%d" (G.cube_index 77 0 0) (G.cube_index 0 77 0) (G.cube_index 0 0 77));
  p "gfx_cube_78" (Printf.sprintf "%d,%d,%d" (G.cube_index 78 0 0) (G.cube_index 0 78 0) (G.cube_index 0 0 78));
  p "gfx_cube_101" (Printf.sprintf "%d,%d,%d" (G.cube_index 101 0 0) (G.cube_index 0 101 0) (G.cube_index 0 0 101));
  p "gfx_cube_102" (Printf.sprintf "%d,%d,%d" (G.cube_index 102 0 0) (G.cube_index 0 102 0) (G.cube_index 0 0 102));
  p "gfx_cube_103" (Printf.sprintf "%d,%d,%d" (G.cube_index 103 0 0) (G.cube_index 0 103 0) (G.cube_index 0 0 103));
  p "gfx_cube_126" (Printf.sprintf "%d,%d,%d" (G.cube_index 126 0 0) (G.cube_index 0 126 0) (G.cube_index 0 0 126));
  p "gfx_cube_127" (Printf.sprintf "%d,%d,%d" (G.cube_index 127 0 0) (G.cube_index 0 127 0) (G.cube_index 0 0 127));
  p "gfx_cube_128" (Printf.sprintf "%d,%d,%d" (G.cube_index 128 0 0) (G.cube_index 0 128 0) (G.cube_index 0 0 128));
  p "gfx_cube_152" (Printf.sprintf "%d,%d,%d" (G.cube_index 152 0 0) (G.cube_index 0 152 0) (G.cube_index 0 0 152));
  p "gfx_cube_153" (Printf.sprintf "%d,%d,%d" (G.cube_index 153 0 0) (G.cube_index 0 153 0) (G.cube_index 0 0 153));
  p "gfx_cube_154" (Printf.sprintf "%d,%d,%d" (G.cube_index 154 0 0) (G.cube_index 0 154 0) (G.cube_index 0 0 154));
  p "gfx_cube_177" (Printf.sprintf "%d,%d,%d" (G.cube_index 177 0 0) (G.cube_index 0 177 0) (G.cube_index 0 0 177));
  p "gfx_cube_178" (Printf.sprintf "%d,%d,%d" (G.cube_index 178 0 0) (G.cube_index 0 178 0) (G.cube_index 0 0 178));
  p "gfx_cube_179" (Printf.sprintf "%d,%d,%d" (G.cube_index 179 0 0) (G.cube_index 0 179 0) (G.cube_index 0 0 179));
  p "gfx_cube_180" (Printf.sprintf "%d,%d,%d" (G.cube_index 180 0 0) (G.cube_index 0 180 0) (G.cube_index 0 0 180));
  p "gfx_cube_203" (Printf.sprintf "%d,%d,%d" (G.cube_index 203 0 0) (G.cube_index 0 203 0) (G.cube_index 0 0 203));
  p "gfx_cube_204" (Printf.sprintf "%d,%d,%d" (G.cube_index 204 0 0) (G.cube_index 0 204 0) (G.cube_index 0 0 204));
  p "gfx_cube_205" (Printf.sprintf "%d,%d,%d" (G.cube_index 205 0 0) (G.cube_index 0 205 0) (G.cube_index 0 0 205));
  p "gfx_cube_228" (Printf.sprintf "%d,%d,%d" (G.cube_index 228 0 0) (G.cube_index 0 228 0) (G.cube_index 0 0 228));
  p "gfx_cube_229" (Printf.sprintf "%d,%d,%d" (G.cube_index 229 0 0) (G.cube_index 0 229 0) (G.cube_index 0 0 229));
  p "gfx_cube_230" (Printf.sprintf "%d,%d,%d" (G.cube_index 230 0 0) (G.cube_index 0 230 0) (G.cube_index 0 0 230));
  p "gfx_cube_231" (Printf.sprintf "%d,%d,%d" (G.cube_index 231 0 0) (G.cube_index 0 231 0) (G.cube_index 0 0 231));
  p "gfx_cube_254" (Printf.sprintf "%d,%d,%d" (G.cube_index 254 0 0) (G.cube_index 0 254 0) (G.cube_index 0 0 254));
  p "gfx_cube_255" (Printf.sprintf "%d,%d,%d" (G.cube_index 255 0 0) (G.cube_index 0 255 0) (G.cube_index 0 0 255));
  p "gfx_cube_256" (Printf.sprintf "%d,%d,%d" (G.cube_index 256 0 0) (G.cube_index 0 256 0) (G.cube_index 0 0 256));
  p "gfx_cube_1000" (Printf.sprintf "%d,%d,%d" (G.cube_index 1000 0 0) (G.cube_index 0 1000 0) (G.cube_index 0 0 1000));
  p "gfx_cube_max" (Printf.sprintf "%d,%d,%d" (G.cube_index max_int 0 0) (G.cube_index 0 max_int 0) (G.cube_index 0 0 max_int));
  p "gfx_cube_min" (Printf.sprintf "%d,%d,%d" (G.cube_index min_int 0 0) (G.cube_index 0 min_int 0) (G.cube_index 0 0 min_int));
  p "gfx_cube_combos" (Printf.sprintf "%d,%d,%d,%d,%d,%d" (G.cube_index 255 255 255) (G.cube_index 255 0 0) (G.cube_index 0 255 0) (G.cube_index 0 0 255) (G.cube_index 128 128 128) (G.cube_index 25 77 230));
  p "gfx_palette" (G.sixel_palette ());
  p "gfx_sixel_0x0" (G.sixel_encode ~width:0 ~height:0 red);
  p "gfx_sixel_0x5" (G.sixel_encode ~width:0 ~height:5 red);
  p "gfx_sixel_5x0" (G.sixel_encode ~width:5 ~height:0 red);
  p "gfx_sixel_negw" (G.sixel_encode ~width:(-3) ~height:5 red);
  p "gfx_sixel_negh" (G.sixel_encode ~width:3 ~height:(-5) red);
  p "gfx_sixel_1x1_red" (G.sixel_encode ~width:1 ~height:1 red);
  p "gfx_sixel_1x1_a127" (G.sixel_encode ~width:1 ~height:1 (px 255 0 0 127));
  p "gfx_sixel_1x1_a128" (G.sixel_encode ~width:1 ~height:1 (px 255 0 0 128));
  p "gfx_sixel_1x1_a0" (G.sixel_encode ~width:1 ~height:1 transp);
  p "gfx_sixel_1x1_empty" (G.sixel_encode ~width:1 ~height:1 "");
  p "gfx_sixel_1x1_trunc1" (G.sixel_encode ~width:1 ~height:1 "\xff");
  p "gfx_sixel_1x1_trunc3" (G.sixel_encode ~width:1 ~height:1 "\xff\x00\x00");
  p "gfx_sixel_2x1_trunc7" (G.sixel_encode ~width:2 ~height:1 (red ^ "\x00\x00\xff"));
  p "gfx_sixel_2x1_red_blue" (G.sixel_encode ~width:2 ~height:1 (red ^ blue));
  p "gfx_sixel_2x1_blue_red" (G.sixel_encode ~width:2 ~height:1 (blue ^ red));
  p "gfx_sixel_1x1_extra" (G.sixel_encode ~width:1 ~height:1 (cat [ red; blue; blue ]));
  p "gfx_sixel_run3" (G.sixel_encode ~width:3 ~height:1 (rep 3 red));
  p "gfx_sixel_run4" (G.sixel_encode ~width:4 ~height:1 (rep 4 red));
  p "gfx_sixel_run5" (G.sixel_encode ~width:5 ~height:1 (rep 5 red));
  p "gfx_sixel_run10" (G.sixel_encode ~width:10 ~height:1 (rep 10 red));
  p "gfx_sixel_run100" (G.sixel_encode ~width:100 ~height:1 (rep 100 red));
  p "gfx_sixel_lead_transp1" (G.sixel_encode ~width:2 ~height:1 (transp ^ red));
  p "gfx_sixel_lead_transp3" (G.sixel_encode ~width:4 ~height:1 (cat [ transp; transp; transp; red ]));
  p "gfx_sixel_lead_transp4" (G.sixel_encode ~width:5 ~height:1 (cat [ rep 4 transp; red ]));
  p "gfx_sixel_trail_transp1" (G.sixel_encode ~width:2 ~height:1 (red ^ transp));
  p "gfx_sixel_trail_transp4" (G.sixel_encode ~width:5 ~height:1 (cat [ red; rep 4 transp ]));
  p "gfx_sixel_mid_transp1" (G.sixel_encode ~width:3 ~height:1 (cat [ red; transp; red ]));
  p "gfx_sixel_mid_transp3" (G.sixel_encode ~width:5 ~height:1 (cat [ red; rep 3 transp; red ]));
  p "gfx_sixel_mid_transp4" (G.sixel_encode ~width:6 ~height:1 (cat [ red; rep 4 transp; red ]));
  p "gfx_sixel_all_transp_3x7" (G.sixel_encode ~width:3 ~height:7 (rep 21 transp));
  p "gfx_sixel_all_transp_1x13" (G.sixel_encode ~width:1 ~height:13 (rep 13 transp));
  p "gfx_sixel_row0_h6" (G.sixel_encode ~width:1 ~height:6 (col [ 0 ] 6));
  p "gfx_sixel_row5_h6" (G.sixel_encode ~width:1 ~height:6 (col [ 5 ] 6));
  p "gfx_sixel_allrows_h6" (G.sixel_encode ~width:1 ~height:6 (col [ 0; 1; 2; 3; 4; 5 ] 6));
  p "gfx_sixel_rows02_h6" (G.sixel_encode ~width:1 ~height:6 (col [ 0; 2 ] 6));
  p "gfx_sixel_row6_h7" (G.sixel_encode ~width:1 ~height:7 (col [ 6 ] 7));
  p "gfx_sixel_rows06_h7" (G.sixel_encode ~width:1 ~height:7 (col [ 0; 6 ] 7));
  p "gfx_sixel_rows0_12_h13" (G.sixel_encode ~width:1 ~height:13 (col [ 0; 12 ] 13));
  p "gfx_sixel_row6_h13" (G.sixel_encode ~width:1 ~height:13 (col [ 6 ] 13));
  p "gfx_sixel_full_2x12" (G.sixel_encode ~width:2 ~height:12 (rep 24 red));
  p "gfx_sixel_2color_2bands" (G.sixel_encode ~width:2 ~height:7 (cat ([ blue; red ] @ List.init 10 (fun _ -> transp) @ [ red; blue ])));
  p "gfx_sixel_q25" (G.sixel_encode ~width:1 ~height:1 (px 25 76 229 255));
  p "gfx_sixel_q26" (G.sixel_encode ~width:1 ~height:1 (px 26 77 230 255));
  p "gfx_sixel_trunc_band2" (G.sixel_encode ~width:1 ~height:7 red);
  p "gfx_sixel_pat_7x13" (G.sixel_encode ~width:7 ~height:13 (pat (7 * 13 * 4)));
  p "gfx_sixel_pat_16x16_trunc" (G.sixel_encode ~width:16 ~height:16 (pat 500));
  ()
