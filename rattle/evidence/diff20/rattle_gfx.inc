// tui_graphics: scenario fragment, assumes hex/p/po/pj and
// crate::tui_graphics declared. Output lines prefixed
// gfx_, mirroring oracle_gfx.inc. Large payloads (kitty
// chunks, sixel palette) are full hex via p. Env cases
// record consulted getenv names in order, pinning
// short-circuit consultation.
pub fn run_gfx() {
    use crate::tui_graphics as g;

    fn env(label: &str, assoc: &[(&[u8], &[u8])]) {
        let mut consulted: Vec<Vec<u8>> = Vec::new();
        let proto = {
            let mut getenv = |name: &[u8]| -> Option<Vec<u8>> {
                consulted.push(Vec::from(name));
                assoc
                    .iter()
                    .find(|(k, _)| *k == name)
                    .map(|(_, v)| Vec::from(*v))
            };
            g::protocol_of_env(&mut getenv)
        };
        let mut out = g::protocol_name(proto);
        out.push(b'|');
        out.extend_from_slice(format!("{}", g::thumbnail_fps(proto)).as_bytes());
        out.push(b'|');
        for (i, name) in consulted.iter().enumerate() {
            if i > 0 {
                out.push(b',');
            }
            out.extend_from_slice(name);
        }
        p(&format!("gfx_env_{}", label), &out);
    }
    fn px(r: u8, gg: u8, b: u8, a: u8) -> Vec<u8> {
        vec![r, gg, b, a]
    }
    fn cat(parts: &[&[u8]]) -> Vec<u8> {
        let mut out = Vec::new();
        for part in parts {
            out.extend_from_slice(part);
        }
        out
    }
    fn rep(n: usize, s: &[u8]) -> Vec<u8> {
        let mut out = Vec::new();
        for _ in 0..n {
            out.extend_from_slice(s);
        }
        out
    }
    fn pat(n: usize) -> Vec<u8> {
        (0..n).map(|i| ((i * 31 + 7) & 255) as u8).collect()
    }
    let red = px(255, 0, 0, 255);
    let blue = px(0, 0, 255, 255);
    let transp = px(255, 0, 0, 0);
    let col = |rows: &[i64], h: i64| -> Vec<u8> {
        let mut out = Vec::new();
        for y in 0..h {
            if rows.contains(&y) {
                out.extend_from_slice(&red);
            } else {
                out.extend_from_slice(&transp);
            }
        }
        out
    };
    { let mut o = g::protocol_name(g::Protocol::Kitty); o.push(b'|'); o.extend_from_slice(format!("{}", g::thumbnail_fps(g::Protocol::Kitty)).as_bytes()); p("gfx_proto_kitty", &o); }
    { let mut o = g::protocol_name(g::Protocol::Sixel); o.push(b'|'); o.extend_from_slice(format!("{}", g::thumbnail_fps(g::Protocol::Sixel)).as_bytes()); p("gfx_proto_sixel", &o); }
    { let mut o = g::protocol_name(g::Protocol::Blocks); o.push(b'|'); o.extend_from_slice(format!("{}", g::thumbnail_fps(g::Protocol::Blocks)).as_bytes()); p("gfx_proto_blocks", &o); }
    env("empty", &[]);
    env("term_empty", &[(b"TERM", b"")]);
    env("xterm", &[(b"TERM", b"xterm-256color")]);
    env("tmux", &[(b"TERM", b"tmux-256color")]);
    env("screen", &[(b"TERM", b"screen.xterm-256color")]);
    env("tmux_upper", &[(b"TERM", b"TMUX-256COLOR")]);
    env("screen_mixed", &[(b"TERM", b"xterm-Screen")]);
    env("tmux_kittyid", &[(b"TERM", b"tmux"), (b"KITTY_WINDOW_ID", b"1")]);
    env("screen_wezterm_prog", &[(b"TERM", b"screen"), (b"TERM_PROGRAM", b"WezTerm")]);
    env("tmux_substring", &[(b"TERM", b"xtmuxx")]);
    env("screen_substring", &[(b"TERM", b"fullscreen")]);
    env("kittyid", &[(b"KITTY_WINDOW_ID", b"1")]);
    env("kittyid_empty", &[(b"KITTY_WINDOW_ID", b"")]);
    env("kittyid_space", &[(b"KITTY_WINDOW_ID", b" ")]);
    env("kittyid_0", &[(b"KITTY_WINDOW_ID", b"0")]);
    env("kitty_term", &[(b"TERM", b"xterm-kitty")]);
    env("kitty_term_upper", &[(b"TERM", b"XTERM-KITTY")]);
    env("ghostty_term", &[(b"TERM", b"xterm-ghostty")]);
    env("ghostty_prog", &[(b"TERM_PROGRAM", b"ghostty")]);
    env("ghostty_prog_case", &[(b"TERM_PROGRAM", b"Ghostty")]);
    env("ghostty_prog_suffix", &[(b"TERM_PROGRAM", b"ghostty.app")]);
    env("ghostty_prog_prefix", &[(b"TERM_PROGRAM", b"xghostty")]);
    env("wezterm_prog", &[(b"TERM_PROGRAM", b"WezTerm")]);
    env("wezterm_prog_upper", &[(b"TERM_PROGRAM", b"WEZTERM")]);
    env("wezterm_prog_suffix", &[(b"TERM_PROGRAM", b"wezterm-foo")]);
    env("wezterm_term_only", &[(b"TERM", b"wezterm")]);
    env("wezterm_pane", &[(b"WEZTERM_PANE", b"3")]);
    env("wezterm_pane_empty", &[(b"WEZTERM_PANE", b"")]);
    env("konsole_term", &[(b"TERM", b"konsole-256color")]);
    env("konsole_upper", &[(b"TERM", b"KONSOLE")]);
    env("konsole_prog_only", &[(b"TERM_PROGRAM", b"konsole")]);
    env("warp_prog", &[(b"TERM_PROGRAM", b"WarpTerminal")]);
    env("warp_prog_lower", &[(b"TERM_PROGRAM", b"warpterminal")]);
    env("warp_prog_short", &[(b"TERM_PROGRAM", b"warp")]);
    env("warp_term", &[(b"TERM", b"warpterminal")]);
    env("foot", &[(b"TERM", b"foot-extra")]);
    env("foot_upper", &[(b"TERM", b"FOOT")]);
    env("mlterm", &[(b"TERM", b"mlterm-256color")]);
    env("contour", &[(b"TERM", b"contour")]);
    env("rio", &[(b"TERM", b"rio")]);
    env("rio_substring_prior", &[(b"TERM", b"prior")]);
    env("sixel_term", &[(b"TERM", b"xterm-sixel")]);
    env("sixel_term_upper", &[(b"TERM", b"XTERM-SIXEL")]);
    env("sixel_env", &[(b"SIXEL", b"1")]);
    env("sixel_env_empty", &[(b"SIXEL", b"")]);
    env("sixel_env_0", &[(b"SIXEL", b"0")]);
    env("foot_prog_only", &[(b"TERM_PROGRAM", b"foot")]);
    env("kittyid_foot", &[(b"TERM", b"foot"), (b"KITTY_WINDOW_ID", b"1")]);
    env("wezterm_prog_foot", &[(b"TERM", b"foot"), (b"TERM_PROGRAM", b"WezTerm")]);
    env("konsole_sixelterm", &[(b"TERM", b"konsole-sixel")]);
    env("foot_sixelenv", &[(b"TERM", b"foot"), (b"SIXEL", b"1")]);
    env("ghosttyterm_foot", &[(b"TERM", b"foot-ghostty")]);
    env("warp_foot", &[(b"TERM", b"foot"), (b"TERM_PROGRAM", b"WarpTerminal")]);
    env("kittyempty_foot", &[(b"TERM", b"foot"), (b"KITTY_WINDOW_ID", b""), (b"WEZTERM_PANE", b"")]);
    env("kittyempty_wezterm_pane", &[(b"KITTY_WINDOW_ID", b""), (b"WEZTERM_PANE", b"1")]);
    env("tmux_foot_sixel", &[(b"TERM", b"tmux-foot"), (b"SIXEL", b"1")]);
    env("consult_kittyid_hit", &[(b"TERM", b"foot"), (b"KITTY_WINDOW_ID", b"1"), (b"WEZTERM_PANE", b"1"), (b"SIXEL", b"1")]);
    env("consult_kittyterm", &[(b"TERM", b"xterm-kitty"), (b"WEZTERM_PANE", b"1"), (b"SIXEL", b"1")]);
    env("consult_ghosttyprog", &[(b"TERM_PROGRAM", b"ghostty"), (b"WEZTERM_PANE", b"1")]);
    env("consult_weztermpane", &[(b"WEZTERM_PANE", b"1"), (b"SIXEL", b"1")]);
    env("consult_konsole", &[(b"TERM", b"konsole"), (b"SIXEL", b"1")]);
    env("consult_foot", &[(b"TERM", b"foot"), (b"SIXEL", b"1")]);
    env("consult_all_miss", &[(b"TERM", b"xterm"), (b"TERM_PROGRAM", b"vscode")]);
    env("consult_tmux_stop", &[(b"TERM", b"tmux"), (b"KITTY_WINDOW_ID", b"1"), (b"WEZTERM_PANE", b"1"), (b"SIXEL", b"1")]);
    env("term_nonascii_kitty", &[(b"TERM", b"\xc3\xa9KITTY")]);
    env("term_nul_kitty", &[(b"TERM", b"x\x00kitty")]);
    p("gfx_b64_len0", &g::base64_encode(&(0..0).map(|i| ((i * 37 + 11) & 255) as u8).collect::<Vec<u8>>()));
    p("gfx_b64_len1", &g::base64_encode(&(0..1).map(|i| ((i * 37 + 11) & 255) as u8).collect::<Vec<u8>>()));
    p("gfx_b64_len2", &g::base64_encode(&(0..2).map(|i| ((i * 37 + 11) & 255) as u8).collect::<Vec<u8>>()));
    p("gfx_b64_len3", &g::base64_encode(&(0..3).map(|i| ((i * 37 + 11) & 255) as u8).collect::<Vec<u8>>()));
    p("gfx_b64_len4", &g::base64_encode(&(0..4).map(|i| ((i * 37 + 11) & 255) as u8).collect::<Vec<u8>>()));
    p("gfx_b64_len5", &g::base64_encode(&(0..5).map(|i| ((i * 37 + 11) & 255) as u8).collect::<Vec<u8>>()));
    p("gfx_b64_len6", &g::base64_encode(&(0..6).map(|i| ((i * 37 + 11) & 255) as u8).collect::<Vec<u8>>()));
    p("gfx_b64_len7", &g::base64_encode(&(0..7).map(|i| ((i * 37 + 11) & 255) as u8).collect::<Vec<u8>>()));
    p("gfx_b64_len8", &g::base64_encode(&(0..8).map(|i| ((i * 37 + 11) & 255) as u8).collect::<Vec<u8>>()));
    p("gfx_b64_abc", &g::base64_encode(&b"abc"[..]));
    p("gfx_b64_ab", &g::base64_encode(&b"ab"[..]));
    p("gfx_b64_a", &g::base64_encode(&b"a"[..]));
    p("gfx_b64_zeros3", &g::base64_encode(&b"\x00\x00\x00"[..]));
    p("gfx_b64_ff3", &g::base64_encode(&b"\xff\xff\xff"[..]));
    p("gfx_b64_ff1", &g::base64_encode(&b"\xff"[..]));
    p("gfx_b64_ff2", &g::base64_encode(&b"\xff\xff"[..]));
    p("gfx_b64_all256", &g::base64_encode(&(0..256).map(|i| i as u8).collect::<Vec<u8>>()));
    p("gfx_b64_pat100", &g::base64_encode(&pat(100)));
    p("gfx_kitty_empty", &g::kitty_encode(1, 2, 3, 4, 5, b""));
    p("gfx_kitty_1px", &g::kitty_encode(1, 1, 1, 1, 1, b"\xff\x00\x00\xff"));
    p("gfx_kitty_neg", &g::kitty_encode(-7, -2, 0, -1, 99, b"abc"));
    p("gfx_kitty_maxmin", &g::kitty_encode(4611686018427387903, 4611686018427387903, -4611686018427387904, 0, -1, b"a"));
    p("gfx_kitty_pat3071", &g::kitty_encode(9, 10, 20, 3, 4, &pat(3071)));
    p("gfx_kitty_pat3072", &g::kitty_encode(9, 10, 20, 3, 4, &pat(3072)));
    p("gfx_kitty_pat3073", &g::kitty_encode(9, 10, 20, 3, 4, &pat(3073)));
    p("gfx_kitty_pat6144", &g::kitty_encode(9, 10, 20, 3, 4, &pat(6144)));
    p("gfx_kitty_pat6145", &g::kitty_encode(9, 10, 20, 3, 4, &pat(6145)));
    p("gfx_kitty_delete_1", &g::kitty_delete(1));
    p("gfx_kitty_delete_neg", &g::kitty_delete(-42));
    p("gfx_kitty_delete_0", &g::kitty_delete(0));
    p("gfx_kitty_delete_max", &g::kitty_delete(4611686018427387903));
    p("gfx_kitty_delete_min", &g::kitty_delete(-4611686018427387904));
    p("gfx_cube_levels", g::cube_levels().iter().map(|v| v.to_string()).collect::<Vec<_>>().join(",").as_bytes());
    p("gfx_cube_-1000", format!("{},{},{}", g::cube_index(-1000, 0, 0), g::cube_index(0, -1000, 0), g::cube_index(0, 0, -1000)).as_bytes());
    p("gfx_cube_-255", format!("{},{},{}", g::cube_index(-255, 0, 0), g::cube_index(0, -255, 0), g::cube_index(0, 0, -255)).as_bytes());
    p("gfx_cube_-26", format!("{},{},{}", g::cube_index(-26, 0, 0), g::cube_index(0, -26, 0), g::cube_index(0, 0, -26)).as_bytes());
    p("gfx_cube_-25", format!("{},{},{}", g::cube_index(-25, 0, 0), g::cube_index(0, -25, 0), g::cube_index(0, 0, -25)).as_bytes());
    p("gfx_cube_-1", format!("{},{},{}", g::cube_index(-1, 0, 0), g::cube_index(0, -1, 0), g::cube_index(0, 0, -1)).as_bytes());
    p("gfx_cube_0", format!("{},{},{}", g::cube_index(0, 0, 0), g::cube_index(0, 0, 0), g::cube_index(0, 0, 0)).as_bytes());
    p("gfx_cube_1", format!("{},{},{}", g::cube_index(1, 0, 0), g::cube_index(0, 1, 0), g::cube_index(0, 0, 1)).as_bytes());
    p("gfx_cube_24", format!("{},{},{}", g::cube_index(24, 0, 0), g::cube_index(0, 24, 0), g::cube_index(0, 0, 24)).as_bytes());
    p("gfx_cube_25", format!("{},{},{}", g::cube_index(25, 0, 0), g::cube_index(0, 25, 0), g::cube_index(0, 0, 25)).as_bytes());
    p("gfx_cube_26", format!("{},{},{}", g::cube_index(26, 0, 0), g::cube_index(0, 26, 0), g::cube_index(0, 0, 26)).as_bytes());
    p("gfx_cube_27", format!("{},{},{}", g::cube_index(27, 0, 0), g::cube_index(0, 27, 0), g::cube_index(0, 0, 27)).as_bytes());
    p("gfx_cube_50", format!("{},{},{}", g::cube_index(50, 0, 0), g::cube_index(0, 50, 0), g::cube_index(0, 0, 50)).as_bytes());
    p("gfx_cube_51", format!("{},{},{}", g::cube_index(51, 0, 0), g::cube_index(0, 51, 0), g::cube_index(0, 0, 51)).as_bytes());
    p("gfx_cube_52", format!("{},{},{}", g::cube_index(52, 0, 0), g::cube_index(0, 52, 0), g::cube_index(0, 0, 52)).as_bytes());
    p("gfx_cube_75", format!("{},{},{}", g::cube_index(75, 0, 0), g::cube_index(0, 75, 0), g::cube_index(0, 0, 75)).as_bytes());
    p("gfx_cube_76", format!("{},{},{}", g::cube_index(76, 0, 0), g::cube_index(0, 76, 0), g::cube_index(0, 0, 76)).as_bytes());
    p("gfx_cube_77", format!("{},{},{}", g::cube_index(77, 0, 0), g::cube_index(0, 77, 0), g::cube_index(0, 0, 77)).as_bytes());
    p("gfx_cube_78", format!("{},{},{}", g::cube_index(78, 0, 0), g::cube_index(0, 78, 0), g::cube_index(0, 0, 78)).as_bytes());
    p("gfx_cube_101", format!("{},{},{}", g::cube_index(101, 0, 0), g::cube_index(0, 101, 0), g::cube_index(0, 0, 101)).as_bytes());
    p("gfx_cube_102", format!("{},{},{}", g::cube_index(102, 0, 0), g::cube_index(0, 102, 0), g::cube_index(0, 0, 102)).as_bytes());
    p("gfx_cube_103", format!("{},{},{}", g::cube_index(103, 0, 0), g::cube_index(0, 103, 0), g::cube_index(0, 0, 103)).as_bytes());
    p("gfx_cube_126", format!("{},{},{}", g::cube_index(126, 0, 0), g::cube_index(0, 126, 0), g::cube_index(0, 0, 126)).as_bytes());
    p("gfx_cube_127", format!("{},{},{}", g::cube_index(127, 0, 0), g::cube_index(0, 127, 0), g::cube_index(0, 0, 127)).as_bytes());
    p("gfx_cube_128", format!("{},{},{}", g::cube_index(128, 0, 0), g::cube_index(0, 128, 0), g::cube_index(0, 0, 128)).as_bytes());
    p("gfx_cube_152", format!("{},{},{}", g::cube_index(152, 0, 0), g::cube_index(0, 152, 0), g::cube_index(0, 0, 152)).as_bytes());
    p("gfx_cube_153", format!("{},{},{}", g::cube_index(153, 0, 0), g::cube_index(0, 153, 0), g::cube_index(0, 0, 153)).as_bytes());
    p("gfx_cube_154", format!("{},{},{}", g::cube_index(154, 0, 0), g::cube_index(0, 154, 0), g::cube_index(0, 0, 154)).as_bytes());
    p("gfx_cube_177", format!("{},{},{}", g::cube_index(177, 0, 0), g::cube_index(0, 177, 0), g::cube_index(0, 0, 177)).as_bytes());
    p("gfx_cube_178", format!("{},{},{}", g::cube_index(178, 0, 0), g::cube_index(0, 178, 0), g::cube_index(0, 0, 178)).as_bytes());
    p("gfx_cube_179", format!("{},{},{}", g::cube_index(179, 0, 0), g::cube_index(0, 179, 0), g::cube_index(0, 0, 179)).as_bytes());
    p("gfx_cube_180", format!("{},{},{}", g::cube_index(180, 0, 0), g::cube_index(0, 180, 0), g::cube_index(0, 0, 180)).as_bytes());
    p("gfx_cube_203", format!("{},{},{}", g::cube_index(203, 0, 0), g::cube_index(0, 203, 0), g::cube_index(0, 0, 203)).as_bytes());
    p("gfx_cube_204", format!("{},{},{}", g::cube_index(204, 0, 0), g::cube_index(0, 204, 0), g::cube_index(0, 0, 204)).as_bytes());
    p("gfx_cube_205", format!("{},{},{}", g::cube_index(205, 0, 0), g::cube_index(0, 205, 0), g::cube_index(0, 0, 205)).as_bytes());
    p("gfx_cube_228", format!("{},{},{}", g::cube_index(228, 0, 0), g::cube_index(0, 228, 0), g::cube_index(0, 0, 228)).as_bytes());
    p("gfx_cube_229", format!("{},{},{}", g::cube_index(229, 0, 0), g::cube_index(0, 229, 0), g::cube_index(0, 0, 229)).as_bytes());
    p("gfx_cube_230", format!("{},{},{}", g::cube_index(230, 0, 0), g::cube_index(0, 230, 0), g::cube_index(0, 0, 230)).as_bytes());
    p("gfx_cube_231", format!("{},{},{}", g::cube_index(231, 0, 0), g::cube_index(0, 231, 0), g::cube_index(0, 0, 231)).as_bytes());
    p("gfx_cube_254", format!("{},{},{}", g::cube_index(254, 0, 0), g::cube_index(0, 254, 0), g::cube_index(0, 0, 254)).as_bytes());
    p("gfx_cube_255", format!("{},{},{}", g::cube_index(255, 0, 0), g::cube_index(0, 255, 0), g::cube_index(0, 0, 255)).as_bytes());
    p("gfx_cube_256", format!("{},{},{}", g::cube_index(256, 0, 0), g::cube_index(0, 256, 0), g::cube_index(0, 0, 256)).as_bytes());
    p("gfx_cube_1000", format!("{},{},{}", g::cube_index(1000, 0, 0), g::cube_index(0, 1000, 0), g::cube_index(0, 0, 1000)).as_bytes());
    p("gfx_cube_max", format!("{},{},{}", g::cube_index(4611686018427387903, 0, 0), g::cube_index(0, 4611686018427387903, 0), g::cube_index(0, 0, 4611686018427387903)).as_bytes());
    p("gfx_cube_min", format!("{},{},{}", g::cube_index(-4611686018427387904, 0, 0), g::cube_index(0, -4611686018427387904, 0), g::cube_index(0, 0, -4611686018427387904)).as_bytes());
    p("gfx_cube_combos", format!("{},{},{},{},{},{}", g::cube_index(255,255,255), g::cube_index(255,0,0), g::cube_index(0,255,0), g::cube_index(0,0,255), g::cube_index(128,128,128), g::cube_index(25,77,230)).as_bytes());
    p("gfx_palette", &g::sixel_palette());
    p("gfx_sixel_0x0", &g::sixel_encode(0, 0, &red));
    p("gfx_sixel_0x5", &g::sixel_encode(0, 5, &red));
    p("gfx_sixel_5x0", &g::sixel_encode(5, 0, &red));
    p("gfx_sixel_negw", &g::sixel_encode(-3, 5, &red));
    p("gfx_sixel_negh", &g::sixel_encode(3, -5, &red));
    p("gfx_sixel_1x1_red", &g::sixel_encode(1, 1, &red));
    p("gfx_sixel_1x1_a127", &g::sixel_encode(1, 1, &px(255,0,0,127)));
    p("gfx_sixel_1x1_a128", &g::sixel_encode(1, 1, &px(255,0,0,128)));
    p("gfx_sixel_1x1_a0", &g::sixel_encode(1, 1, &transp));
    p("gfx_sixel_1x1_empty", &g::sixel_encode(1, 1, b""));
    p("gfx_sixel_1x1_trunc1", &g::sixel_encode(1, 1, b"\xff"));
    p("gfx_sixel_1x1_trunc3", &g::sixel_encode(1, 1, b"\xff\x00\x00"));
    p("gfx_sixel_2x1_trunc7", &g::sixel_encode(2, 1, &cat(&[&red, b"\x00\x00\xff"])));
    p("gfx_sixel_2x1_red_blue", &g::sixel_encode(2, 1, &cat(&[&red, &blue])));
    p("gfx_sixel_2x1_blue_red", &g::sixel_encode(2, 1, &cat(&[&blue, &red])));
    p("gfx_sixel_1x1_extra", &g::sixel_encode(1, 1, &cat(&[&red, &blue, &blue])));
    p("gfx_sixel_run3", &g::sixel_encode(3, 1, &rep(3, &red)));
    p("gfx_sixel_run4", &g::sixel_encode(4, 1, &rep(4, &red)));
    p("gfx_sixel_run5", &g::sixel_encode(5, 1, &rep(5, &red)));
    p("gfx_sixel_run10", &g::sixel_encode(10, 1, &rep(10, &red)));
    p("gfx_sixel_run100", &g::sixel_encode(100, 1, &rep(100, &red)));
    p("gfx_sixel_lead_transp1", &g::sixel_encode(2, 1, &cat(&[&transp, &red])));
    p("gfx_sixel_lead_transp3", &g::sixel_encode(4, 1, &cat(&[&transp, &transp, &transp, &red])));
    p("gfx_sixel_lead_transp4", &g::sixel_encode(5, 1, &cat(&[&rep(4, &transp), &red])));
    p("gfx_sixel_trail_transp1", &g::sixel_encode(2, 1, &cat(&[&red, &transp])));
    p("gfx_sixel_trail_transp4", &g::sixel_encode(5, 1, &cat(&[&red, &rep(4, &transp)])));
    p("gfx_sixel_mid_transp1", &g::sixel_encode(3, 1, &cat(&[&red, &transp, &red])));
    p("gfx_sixel_mid_transp3", &g::sixel_encode(5, 1, &cat(&[&red, &rep(3, &transp), &red])));
    p("gfx_sixel_mid_transp4", &g::sixel_encode(6, 1, &cat(&[&red, &rep(4, &transp), &red])));
    p("gfx_sixel_all_transp_3x7", &g::sixel_encode(3, 7, &rep(21, &transp)));
    p("gfx_sixel_all_transp_1x13", &g::sixel_encode(1, 13, &rep(13, &transp)));
    p("gfx_sixel_row0_h6", &g::sixel_encode(1, 6, &col(&[0], 6)));
    p("gfx_sixel_row5_h6", &g::sixel_encode(1, 6, &col(&[5], 6)));
    p("gfx_sixel_allrows_h6", &g::sixel_encode(1, 6, &col(&[0,1,2,3,4,5], 6)));
    p("gfx_sixel_rows02_h6", &g::sixel_encode(1, 6, &col(&[0,2], 6)));
    p("gfx_sixel_row6_h7", &g::sixel_encode(1, 7, &col(&[6], 7)));
    p("gfx_sixel_rows06_h7", &g::sixel_encode(1, 7, &col(&[0,6], 7)));
    p("gfx_sixel_rows0_12_h13", &g::sixel_encode(1, 13, &col(&[0,12], 13)));
    p("gfx_sixel_row6_h13", &g::sixel_encode(1, 13, &col(&[6], 13)));
    p("gfx_sixel_full_2x12", &g::sixel_encode(2, 12, &rep(24, &red)));
    p("gfx_sixel_2color_2bands", &g::sixel_encode(2, 7, &cat(&[&blue, &red, &rep(10, &transp), &red, &blue])));
    p("gfx_sixel_q25", &g::sixel_encode(1, 1, &px(25,76,229,255)));
    p("gfx_sixel_q26", &g::sixel_encode(1, 1, &px(26,77,230,255)));
    p("gfx_sixel_trunc_band2", &g::sixel_encode(1, 7, &red));
    p("gfx_sixel_pat_7x13", &g::sixel_encode(7, 13, &pat(7 * 13 * 4)));
    p("gfx_sixel_pat_16x16_trunc", &g::sixel_encode(16, 16, &pat(500)));
}
