// Slice23 scenario fragment: tui_slash. Spliced into main23
// after pub mod tui_slash and the p/pi/pb/hex helpers (p label
// &[u8] prints hex). Mirror of tui_slash_oracle.inc; entry
// ts_run. All module references are crate::tui_slash:: paths.

fn ts_v(ts_s: &[u8]) -> Vec<u8> {
    Vec::from(ts_s)
}

fn ts_join(ts_parts: Vec<Vec<u8>>) -> Vec<u8> {
    let mut ts_out = Vec::new();
    for (ts_i, ts_part) in ts_parts.iter().enumerate() {
        if ts_i > 0 {
            ts_out.push(b'|');
        }
        ts_out.extend_from_slice(ts_part);
    }
    ts_out
}

fn ts_opt(ts_o: &Option<Vec<u8>>) -> Vec<u8> {
    match ts_o {
        None => ts_v(b"N:"),
        Some(ts_s) => {
            let mut ts_out = ts_v(b"S:");
            ts_out.extend_from_slice(ts_s);
            ts_out
        }
    }
}

fn ts_bool(ts_b: bool) -> Vec<u8> {
    if ts_b {
        ts_v(b"1")
    } else {
        ts_v(b"0")
    }
}

fn ts_ctx(ts_c: crate::tui_slash::Context) -> Vec<u8> {
    match ts_c {
        crate::tui_slash::Context::App => ts_v(b"App"),
        crate::tui_slash::Context::Prompt => ts_v(b"Prompt"),
        crate::tui_slash::Context::Session => ts_v(b"Session"),
        crate::tui_slash::Context::Feature => ts_v(b"Feature"),
    }
}

fn ts_kind(ts_k: crate::tui_slash::OptionKind) -> Vec<u8> {
    match ts_k {
        crate::tui_slash::OptionKind::OFile => ts_v(b"OFile"),
        crate::tui_slash::OptionKind::OAgent => ts_v(b"OAgent"),
        crate::tui_slash::OptionKind::OSkill => ts_v(b"OSkill"),
        crate::tui_slash::OptionKind::OReference => ts_v(b"OReference"),
        crate::tui_slash::OptionKind::OCommand => ts_v(b"OCommand"),
    }
}

fn ts_aliases(ts_aliases: &[Vec<u8>]) -> Vec<u8> {
    let mut ts_out = Vec::new();
    for (ts_i, ts_a) in ts_aliases.iter().enumerate() {
        if ts_i > 0 {
            ts_out.push(b',');
        }
        ts_out.extend_from_slice(ts_a);
    }
    ts_out
}

fn ts_cmd_line(ts_c: &crate::tui_slash::Command) -> Vec<u8> {
    ts_join(vec![
        ts_c.id.clone(),
        ts_c.title.clone(),
        ts_opt(&ts_c.description),
        ts_c.group.clone(),
        ts_c.name.clone(),
        ts_aliases(&ts_c.aliases),
        ts_bool(ts_c.arguments),
        ts_ctx(ts_c.context),
        ts_bool(ts_c.conditional),
    ])
}

fn ts_opt_line(ts_o: &crate::tui_slash::CompletionOption) -> Vec<u8> {
    ts_join(vec![
        ts_o.display.clone(),
        ts_o.value.clone(),
        ts_opt(&ts_o.description),
        ts_kind(ts_o.kind),
        ts_bool(ts_o.is_directory),
        ts_aliases(&ts_o.aliases),
        ts_bool(ts_o.queueable),
        ts_bool(ts_o.takes_arguments),
        ts_opt(&ts_o.command_id),
    ])
}

fn ts_dump_options(
    ts_label: &str,
    ts_opts: &[crate::tui_slash::CompletionOption],
) {
    pi(&format!("{}.count", ts_label), ts_opts.len() as i64);
    for (ts_i, ts_o) in ts_opts.iter().enumerate() {
        p(&format!("{}.{}", ts_label, ts_i), &ts_opt_line(ts_o));
    }
}

fn ts_dump_mini(ts_label: &str, ts_opts: &[crate::tui_slash::MiniOption]) {
    pi(&format!("{}.count", ts_label), ts_opts.len() as i64);
    for (ts_i, ts_o) in ts_opts.iter().enumerate() {
        p(
            &format!("{}.{}", ts_label, ts_i),
            &ts_join(vec![
                ts_o.mini_name.clone(),
                ts_o.mini_display.clone(),
                ts_o.mini_description.clone(),
            ]),
        );
    }
}

fn ts_srv(
    ts_name: &[u8],
    ts_desc: Option<&[u8]>,
) -> crate::tui_slash::ServerCommand {
    crate::tui_slash::ServerCommand {
        server_name: ts_v(ts_name),
        server_description: ts_desc.map(|ts_d| ts_v(ts_d)),
    }
}

fn ts_plug(
    ts_id: &[u8],
    ts_name: &[u8],
    ts_aliases_in: &[&[u8]],
    ts_desc: Option<&[u8]>,
    ts_args: bool,
) -> crate::tui_slash::PluginCommand {
    crate::tui_slash::PluginCommand {
        plugin_id: ts_v(ts_id),
        plugin_name: ts_v(ts_name),
        plugin_aliases: ts_aliases_in.iter().map(|ts_a| ts_v(ts_a)).collect(),
        plugin_description: ts_desc.map(|ts_d| ts_v(ts_d)),
        plugin_arguments: ts_args,
    }
}

fn ts_run() {
    let ts_registry = crate::tui_slash::registry();
    pi("ts.reg.count", ts_registry.len() as i64);
    for (ts_i, ts_c) in ts_registry.iter().enumerate() {
        p(&format!("ts.reg.{}", ts_i), &ts_cmd_line(ts_c));
    }
    let ts_names: Vec<&[u8]> = vec![
        b"sessions", b"resume", b"continue", b"session", b"new",
        b"clear", b"open", b"projects", b"project", b"models",
        b"model", b"agents", b"agent", b"usage", b"mcps", b"variants",
        b"thinking", b"effort", b"connect", b"login", b"auth",
        b"highlights", b"settings", b"status", b"update", b"pair",
        b"web", b"restart", b"reload", b"debug", b"themes", b"theme",
        b"help", b"exit", b"quit", b"q", b"cd", b"editor", b"skills",
        b"worktrees", b"worktree", b"rename", b"timeline", b"find",
        b"fork", b"compact", b"undo", b"redo", b"copy", b"export",
        b"terminal", b"btw", b"diff", b"plugins", b"stats", b"",
        b"New", b"NEW", b"Sessions", b"SESSION", b"Model", b"MODEL",
        b"Q", b"Quit", b"EXIT", b"/new", b" new", b"new ", b"new\t",
        b"unknown", b"fmt", b"form", b"permission", b"goal",
        b"automation", b"review", b"init", b"mcp", b"variant",
        b"setting", b"stat", b"plugin", b"new\x00", b"\xffnew",
        b"n\xc3\xa9w",
    ];
    for (ts_i, ts_n) in ts_names.iter().enumerate() {
        let (ts_found, ts_id, ts_cname, ts_cctx) =
            match crate::tui_slash::resolve(ts_n) {
                None => (ts_v(b"0"), Vec::new(), Vec::new(), Vec::new()),
                Some(ts_c) => (
                    ts_v(b"1"),
                    ts_c.id.clone(),
                    ts_c.name.clone(),
                    ts_ctx(ts_c.context),
                ),
            };
        p(
            &format!("ts.resolve.{}", ts_i),
            &ts_join(vec![
                ts_v(ts_n),
                ts_found,
                ts_id,
                ts_cname,
                ts_cctx,
                ts_bool(crate::tui_slash::is_slash_name(ts_n)),
                ts_bool(crate::tui_slash::is_session_command_name(ts_n)),
            ]),
        );
    }
    let ts_builtins = crate::tui_slash::builtin_server_commands();
    pi("ts.builtin.count", ts_builtins.len() as i64);
    for (ts_i, (ts_n, ts_d)) in ts_builtins.iter().enumerate() {
        p(
            &format!("ts.builtin.{}", ts_i),
            &ts_join(vec![ts_n.clone(), ts_d.clone()]),
        );
    }
    let ts_isbuiltin_names: Vec<&[u8]> = vec![
        b"goal", b"automation", b"review", b"init", b"Goal", b"GOAL",
        b"", b"/goal", b" goal", b"new", b"goals",
    ];
    for (ts_i, ts_n) in ts_isbuiltin_names.iter().enumerate() {
        p(
            &format!("ts.isbuiltin.{}", ts_i),
            &ts_join(vec![
                ts_v(ts_n),
                ts_bool(crate::tui_slash::is_builtin_server_command(ts_n)),
            ]),
        );
    }
    let ts_goal = crate::tui_slash::goal_server_command();
    p(
        "ts.goalcmd",
        &ts_join(vec![
            ts_goal.server_name.clone(),
            ts_opt(&ts_goal.server_description),
        ]),
    );
    let ts_mini_builtins = crate::tui_slash::mini_builtins();
    pi("ts.minibuiltin.count", ts_mini_builtins.len() as i64);
    for (ts_i, (ts_n, ts_d)) in ts_mini_builtins.iter().enumerate() {
        p(
            &format!("ts.minibuiltin.{}", ts_i),
            &ts_join(vec![ts_n.clone(), ts_d.clone()]),
        );
    }
    // Tui_input completion_option constructor subset.
    p(
        "ts.ctor.0",
        &ts_opt_line(&crate::tui_slash::completion_option(
            None,
            false,
            Vec::new(),
            false,
            false,
            None,
            crate::tui_slash::OptionKind::OFile,
            ts_v(b"@x"),
            ts_v(b"x"),
        )),
    );
    p(
        "ts.ctor.1",
        &ts_opt_line(&crate::tui_slash::completion_option(
            Some(ts_v(b"d")),
            true,
            vec![ts_v(b"a1"), ts_v(b"a2")],
            true,
            true,
            Some(ts_v(b"cid")),
            crate::tui_slash::OptionKind::OReference,
            ts_v(b"@y"),
            ts_v(b"y"),
        )),
    );
    let mut ts_o = crate::tui_slash::default_completion_options();
    ts_dump_options(
        "ts.comp.default",
        &crate::tui_slash::completion_options(&ts_o),
    );
    ts_o.in_session = false;
    ts_dump_options(
        "ts.comp.nosession",
        &crate::tui_slash::completion_options(&ts_o),
    );
    let mut ts_o = crate::tui_slash::default_completion_options();
    ts_o.highlights = true;
    ts_o.update = true;
    ts_o.restart = true;
    ts_dump_options(
        "ts.comp.condall",
        &crate::tui_slash::completion_options(&ts_o),
    );
    let mut ts_o = crate::tui_slash::default_completion_options();
    ts_o.highlights = true;
    ts_dump_options(
        "ts.comp.highlights",
        &crate::tui_slash::completion_options(&ts_o),
    );
    let mut ts_o = crate::tui_slash::default_completion_options();
    ts_o.update = true;
    ts_dump_options(
        "ts.comp.update",
        &crate::tui_slash::completion_options(&ts_o),
    );
    let mut ts_o = crate::tui_slash::default_completion_options();
    ts_o.restart = true;
    ts_dump_options(
        "ts.comp.restart",
        &crate::tui_slash::completion_options(&ts_o),
    );
    let mut ts_o = crate::tui_slash::default_completion_options();
    ts_o.goal_enabled = false;
    ts_dump_options(
        "ts.comp.goaloff",
        &crate::tui_slash::completion_options(&ts_o),
    );
    ts_o.in_session = false;
    ts_dump_options(
        "ts.comp.goaloff-nosession",
        &crate::tui_slash::completion_options(&ts_o),
    );
    let mut ts_o = crate::tui_slash::default_completion_options();
    ts_o.server = vec![
        ts_srv(b"goal", None),
        ts_srv(b"custom", Some(b"custom desc")),
        ts_srv(b"goal", Some(b"second goal")),
        ts_srv(b"new", Some(b"server new dup builtin")),
        ts_srv(b"automation", Some(b"custom automation")),
        ts_srv(b"custom", Some(b"custom again")),
    ];
    ts_dump_options(
        "ts.comp.server-override",
        &crate::tui_slash::completion_options(&ts_o),
    );
    let mut ts_o = crate::tui_slash::default_completion_options();
    ts_o.goal_enabled = false;
    ts_o.server = vec![ts_srv(b"goal", Some(b"my goal"))];
    ts_dump_options(
        "ts.comp.server-override-goaloff",
        &crate::tui_slash::completion_options(&ts_o),
    );
    let mut ts_o = crate::tui_slash::default_completion_options();
    ts_o.server = vec![
        ts_srv(b"new", Some(b"server new")),
        ts_srv(b"zeta", None),
    ];
    ts_o.plugin = vec![
        ts_plug(b"p.new", b"new", &[], None, false),
        ts_plug(
            b"p.new2",
            b"new",
            &[b"nn"],
            Some(b"second plugin new"),
            true,
        ),
        ts_plug(b"p.zeta", b"zeta", &[], Some(b"plugin zeta"), false),
        ts_plug(
            b"p.long",
            b"a",
            &[b"averyverylongaliasname"],
            None,
            true,
        ),
    ];
    ts_dump_options(
        "ts.comp.plugin-ties",
        &crate::tui_slash::completion_options(&ts_o),
    );
    let mut ts_o = crate::tui_slash::default_completion_options();
    ts_o.goal_enabled = false;
    ts_o.in_session = false;
    ts_o.server = vec![
        ts_srv(b"apple", None),
        ts_srv(b"Apple", None),
        ts_srv(b"Zebra", None),
        ts_srv(b"0abc", None),
        ts_srv(b"_x", None),
        ts_srv(b"", Some(b"empty name")),
        ts_srv(b"\xc3\xa9clair", None),
        ts_srv(b"apple", Some(b"apple dup")),
        ts_srv(b"app", None),
        ts_srv(b"apple-pie", None),
    ];
    ts_dump_options(
        "ts.comp.sort-bytes",
        &crate::tui_slash::completion_options(&ts_o),
    );
    ts_dump_mini("ts.mini.default", &crate::tui_slash::mini_options(&[]));
    let ts_mini_server: Vec<(Vec<u8>, Vec<u8>, Vec<u8>)> = vec![
        (ts_v(b"editor"), ts_v(b"hidden editor"), ts_v(b"server")),
        (ts_v(b"new"), ts_v(b"hidden new"), ts_v(b"mcp")),
        (ts_v(b"q"), ts_v(b"hidden q"), ts_v(b"server")),
        (ts_v(b"Editor"), ts_v(b"case not hidden"), ts_v(b"server")),
        (ts_v(b"goal"), ts_v(b"goal desc"), ts_v(b"server")),
        (ts_v(b"foo"), ts_v(b"foo mcp"), ts_v(b"mcp")),
        (ts_v(b"foo"), ts_v(b"foo plain dup"), ts_v(b"server")),
        (ts_v(b"foo-bar"), ts_v(b"foo-bar desc"), ts_v(b"server")),
        (ts_v(b"bar"), ts_v(b"bar MCP upper"), ts_v(b"MCP")),
        (ts_v(b"baz"), ts_v(b"baz mcp space"), ts_v(b"mcp ")),
        (ts_v(b""), ts_v(b"empty name"), ts_v(b"server")),
        (ts_v(b""), ts_v(b"empty mcp"), ts_v(b"mcp")),
        (ts_v(b"compact"), ts_v(b"hidden compact"), ts_v(b"server")),
        (ts_v(b"exit"), ts_v(b"hidden exit"), ts_v(b"server")),
        (ts_v(b"quit"), ts_v(b"hidden quit"), ts_v(b"server")),
        (
            ts_v(b"settings"),
            ts_v(b"hidden settings"),
            ts_v(b"server"),
        ),
        (ts_v(b"Zebra"), ts_v(b"zebra"), ts_v(b"mcp")),
        (ts_v(b"apple"), ts_v(b"apple"), ts_v(b"server")),
    ];
    ts_dump_mini(
        "ts.mini.mix",
        &crate::tui_slash::mini_options(&ts_mini_server),
    );
}
