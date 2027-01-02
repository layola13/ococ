fn pkg_auth(auth: provider_packages::AuthKind) -> &'static str {
    match auth {
        provider_packages::AuthKind::ApiKey => "api-key",
        provider_packages::AuthKind::AuthToken => "auth-token",
        provider_packages::AuthKind::AccessToken => "access-token",
        provider_packages::AuthKind::Sigv4 => "sigv4",
    }
}

fn pkg_run() {
    println!(
        "pkg-table {} aliases {} all {} keyless {}",
        provider_packages::table().len(),
        provider_packages::aliases().len(),
        provider_packages::all().len(),
        provider_packages::keyless_allowlist().len()
    );
    for (name, spec) in provider_packages::table() {
        println!(
            "pkg {} {} {} {}",
            hex(&name),
            hex(&spec.provider),
            hex(&spec.api),
            pkg_auth(spec.auth)
        );
    }
    for (name, target) in provider_packages::aliases() {
        println!("pkg-alias {} {}", hex(&name), hex(&target));
    }
    for name in provider_packages::all() {
        p("pkg-all", &name);
    }
    for name in provider_packages::keyless_allowlist() {
        p("pkg-keyless", &name);
    }
    for (i, s) in [
        &b"auth-token"[..],
        b"access-token",
        b"sigv4",
        b"api-key",
        b"",
        b"AUTH-TOKEN",
        b"sigv4 ",
    ]
    .iter()
    .enumerate()
    {
        println!(
            "auth-of {} {}",
            i,
            pkg_auth(provider_packages::auth_of_string(s))
        );
    }
    let specs: Vec<&[u8]> = vec![
        b"@opencode/ai/providers/openai",
        b"@opencode/ai/providers/openai-compatible-responses",
        b"@opencode-ai/ai/providers/openai",
        b"@opencode-ai/ai/providers/openai-compatible-responses",
        b"@opencode/ai/providers/nope",
        b"@opencode/ai/",
        b"@opencode/ai",
        b"@opencode-ai/ai/",
        b"@opencode-ai/ai",
        b"",
        b"openai",
        b"@opencode/ai/providers/anthropic",
        b"@opencode/ai/providers/google-vertex",
        b"@opencode/ai/providers/google-vertex-messages",
        b"@opencode/ai/providers/amazon-bedrock",
        b"@opencode/ai/providers/azure/chat",
        b"@opencode/ai/providers/azure",
        b"@opencode/ai/providers/baseten/decisions",
        b"@opencode/ai/providers/google/interactions",
        b"@opencode/ai/providers/google/embeddings",
        b"@opencode/ai/providers/openai-compatible/embeddings",
        b"@opencode/ai/providers/openai-compatible",
        b"@opencode/ai/providers/xai/videos",
        b"@OPCODE/ai/providers/openai",
    ];
    for (i, s) in specs.iter().enumerate() {
        let got = match provider_packages::get(s) {
            None => "-".to_string(),
            Some(spec) => format!(
                "{}/{}/{}",
                hex(&spec.provider),
                hex(&spec.api),
                pkg_auth(spec.auth)
            ),
        };
        println!(
            "pkgq{} mem={} get={} pkgname={} loadable={} apikey={} apikey-none={} oauth={}",
            i,
            provider_packages::mem_all(s),
            got,
            match provider_packages::package_name(s) {
                None => "-".to_string(),
                Some(n) => hex(&n),
            },
            provider_packages::loadable(s),
            provider_packages::uses_api_key_auth(Some(s)),
            provider_packages::uses_api_key_auth(None),
            hex(&provider_packages::oauth_token_key(s))
        );
    }
    for (name, _) in provider_packages::table() {
        println!(
            "pkgflags {} {} {} {}",
            hex(&name),
            provider_packages::loadable(&name),
            provider_packages::uses_api_key_auth(Some(&name)),
            hex(&provider_packages::oauth_token_key(&name))
        );
    }
}
