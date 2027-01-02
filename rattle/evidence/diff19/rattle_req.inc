// ai_llm_request: scenario fragment, assumes hex/p/po/pj and
// crate::json / crate::ai_llm_request modules declared.
// Output lines prefixed req_, mirroring oracle_req.inc.
pub fn run_req() {
    use crate::ai_llm_request as rq;
    use crate::json::Json;

    fn msg_s(m: &rq::Message) -> Vec<u8> {
        let mut out = m.role.clone();
        out.push(b'\n');
        for (i, part) in m.content.iter().enumerate() {
            if i > 0 {
                out.push(b'\n');
            }
            out.extend_from_slice(&crate::json::to_string(part));
        }
        out
    }
    fn join_fields(fields: &[Vec<u8>]) -> Vec<u8> {
        let mut out = Vec::new();
        for (i, field) in fields.iter().enumerate() {
            if i > 0 {
                out.push(b',');
            }
            out.extend_from_slice(field);
        }
        out
    }
    fn show_req(label: &str, req: &rq::Request) {
        let mut head = Vec::new();
        head.extend_from_slice(&req.model_id);
        head.push(b'|');
        head.extend_from_slice(&req.provider);
        head.push(b'|');
        head.extend_from_slice(&req.kind);
        head.push(b'|');
        match req.max_tokens {
            None => head.extend_from_slice(b"None"),
            Some(n) => head.extend_from_slice(format!("{}", n).as_bytes()),
        }
        head.push(b'|');
        match req.temperature {
            None => head.extend_from_slice(b"None"),
            Some(f) => {
                head.extend_from_slice(format!("{:016x}", f.to_bits()).as_bytes())
            }
        }
        p(&format!("{}_head", label), &head);
        for (i, j) in req.system.iter().enumerate() {
            pj(&format!("{}_sys_{}", label, i), j);
        }
        for (i, m) in req.messages.iter().enumerate() {
            p(&format!("{}_msg_{}", label, i), &msg_s(m));
        }
        for (i, t) in req.tools.iter().enumerate() {
            pj(&format!("{}_tool_{}", label, i), &rq::tool_entry_to_json(t));
        }
        match &req.tool_choice {
            None => println!("{}_choice None", label),
            Some(c) => pj(&format!("{}_choice", label), &rq::tool_choice_to_json(c)),
        }
        let optionals: [(&str, &Option<Json>); 4] = [
            ("native", &req.native),
            ("http", &req.http),
            ("model_options", &req.model_options),
            ("model_compatibility", &req.model_compatibility),
        ];
        for (k, v) in optionals.iter() {
            match v {
                None => println!("{}_{} None", label, k),
                Some(j) => pj(&format!("{}_{}", label, k), j),
            }
        }
    }

    p(
        "req_gen_fields",
        &join_fields(&rq::generation_option_fields()),
    );
    p(
        "req_gen_count",
        format!("{}", rq::generation_option_fields().len()).as_bytes(),
    );
    pj("req_entry_0", &rq::tool_entry_to_json(&rq::ToolEntry::Tool { name: Vec::from(&b"search"[..]), description: Vec::from(&b"Search things"[..]), input_schema: Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"object"[..]))), (Vec::from(&b"properties"[..]), Json::Object(vec![(Vec::from(&b"q"[..]), Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"string"[..])))]))])), (Vec::from(&b"required"[..]), Json::Array(vec![Json::String(Vec::from(&b"q"[..]))]))]), async_: Some(true) }));
    pj("req_entry_1", &rq::tool_entry_to_json(&rq::ToolEntry::Tool { name: Vec::from(&b"search"[..]), description: Vec::from(&b"Search things"[..]), input_schema: Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"object"[..]))), (Vec::from(&b"properties"[..]), Json::Object(vec![(Vec::from(&b"q"[..]), Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"string"[..])))]))])), (Vec::from(&b"required"[..]), Json::Array(vec![Json::String(Vec::from(&b"q"[..]))]))]), async_: Some(false) }));
    pj("req_entry_2", &rq::tool_entry_to_json(&rq::ToolEntry::Tool { name: Vec::from(&b""[..]), description: Vec::from(&b""[..]), input_schema: Json::Null, async_: None }));
    pj("req_entry_3", &rq::tool_entry_to_json(&rq::ToolEntry::Tool { name: Vec::from(&b"\xc3\xa9tool"[..]), description: Vec::from(&b"desc \"quoted\" \\ \n"[..]), input_schema: Json::Array(vec![Json::Number(Vec::from(&b"1"[..])), Json::String(Vec::from(&b"x"[..]))]), async_: None }));
    pj("req_entry_4", &rq::tool_entry_to_json(&rq::ToolEntry::Namespace { name: Vec::from(&b"ns"[..]), description: Some(Vec::from(&b"the namespace"[..])), tools: vec![rq::ToolEntry::Tool { name: Vec::from(&b"a"[..]), description: Vec::from(&b"da"[..]), input_schema: Json::Object(vec![]), async_: None }] }));
    pj("req_entry_5", &rq::tool_entry_to_json(&rq::ToolEntry::Namespace { name: Vec::from(&b"ns"[..]), description: None, tools: vec![] }));
    pj("req_entry_6", &rq::tool_entry_to_json(&rq::ToolEntry::Namespace { name: Vec::from(&b""[..]), description: Some(Vec::from(&b""[..])), tools: vec![rq::ToolEntry::Namespace { name: Vec::from(&b"x"[..]), description: None, tools: vec![rq::ToolEntry::Namespace { name: Vec::from(&b"y"[..]), description: Some(Vec::from(&b"yd"[..])), tools: vec![] }] }] }));
    pj("req_entry_7", &rq::tool_entry_to_json(&rq::ToolEntry::Namespace { name: Vec::from(&b"root"[..]), description: Some(Vec::from(&b"root ns"[..])), tools: vec![rq::ToolEntry::Tool { name: Vec::from(&b"search"[..]), description: Vec::from(&b"Search things"[..]), input_schema: Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"object"[..]))), (Vec::from(&b"properties"[..]), Json::Object(vec![(Vec::from(&b"q"[..]), Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"string"[..])))]))])), (Vec::from(&b"required"[..]), Json::Array(vec![Json::String(Vec::from(&b"q"[..]))]))]), async_: Some(true) }, rq::ToolEntry::Namespace { name: Vec::from(&b"inner"[..]), description: None, tools: vec![rq::ToolEntry::Tool { name: Vec::from(&b"deep"[..]), description: Vec::from(&b""[..]), input_schema: Json::Object(vec![]), async_: Some(false) }, rq::ToolEntry::Namespace { name: Vec::from(&b"leaf"[..]), description: Some(Vec::from(&b""[..])), tools: vec![] }] }, rq::ToolEntry::Tool { name: Vec::from(&b"plain"[..]), description: Vec::from(&b"p"[..]), input_schema: Json::Null, async_: None }] }));
    pj("req_of_0", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"tool"[..]))), (Vec::from(&b"name"[..]), Json::String(Vec::from(&b"search"[..]))), (Vec::from(&b"description"[..]), Json::String(Vec::from(&b"Search"[..]))), (Vec::from(&b"inputSchema"[..]), Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"object"[..]))), (Vec::from(&b"properties"[..]), Json::Object(vec![(Vec::from(&b"q"[..]), Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"string"[..])))]))])), (Vec::from(&b"required"[..]), Json::Array(vec![Json::String(Vec::from(&b"q"[..]))]))])), (Vec::from(&b"async"[..]), Json::Bool(true))]))));
    pj("req_of_1", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"namespace"[..]))), (Vec::from(&b"name"[..]), Json::String(Vec::from(&b"root"[..]))), (Vec::from(&b"description"[..]), Json::String(Vec::from(&b"r"[..]))), (Vec::from(&b"tools"[..]), Json::Array(vec![Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"tool"[..]))), (Vec::from(&b"name"[..]), Json::String(Vec::from(&b"a"[..]))), (Vec::from(&b"description"[..]), Json::String(Vec::from(&b"da"[..]))), (Vec::from(&b"inputSchema"[..]), Json::Object(vec![])), (Vec::from(&b"async"[..]), Json::Bool(false))]), Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"namespace"[..]))), (Vec::from(&b"name"[..]), Json::String(Vec::from(&b"inner"[..]))), (Vec::from(&b"tools"[..]), Json::Array(vec![Json::Object(vec![(Vec::from(&b"name"[..]), Json::String(Vec::from(&b"deep"[..])))])]))])]))]))));
    pj("req_of_2", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Object(vec![]))));
    pj("req_of_3", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"namespace"[..])))]))));
    pj("req_of_4", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"tool"[..])))]))));
    pj("req_of_5", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"Namespace"[..]))), (Vec::from(&b"name"[..]), Json::String(Vec::from(&b"n"[..]))), (Vec::from(&b"description"[..]), Json::String(Vec::from(&b"d"[..]))), (Vec::from(&b"tools"[..]), Json::Array(vec![Json::Object(vec![])]))]))));
    pj("req_of_6", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Object(vec![(Vec::from(&b"type"[..]), Json::Number(Vec::from(&b"3"[..]))), (Vec::from(&b"name"[..]), Json::String(Vec::from(&b"n"[..]))), (Vec::from(&b"description"[..]), Json::String(Vec::from(&b"d"[..]))), (Vec::from(&b"inputSchema"[..]), Json::Array(vec![Json::Number(Vec::from(&b"1"[..]))])), (Vec::from(&b"async"[..]), Json::Bool(true))]))));
    pj("req_of_7", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Object(vec![(Vec::from(&b"type"[..]), Json::Null), (Vec::from(&b"name"[..]), Json::String(Vec::from(&b"n"[..]))), (Vec::from(&b"async"[..]), Json::Bool(false))]))));
    pj("req_of_8", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Object(vec![(Vec::from(&b"type"[..]), Json::Bool(true)), (Vec::from(&b"name"[..]), Json::String(Vec::from(&b"n"[..])))]))));
    pj("req_of_9", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Object(vec![(Vec::from(&b"name"[..]), Json::String(Vec::from(&b"n"[..]))), (Vec::from(&b"description"[..]), Json::String(Vec::from(&b"d"[..]))), (Vec::from(&b"tools"[..]), Json::Array(vec![Json::Object(vec![])]))]))));
    pj("req_of_10", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"namespace"[..]))), (Vec::from(&b"name"[..]), Json::Number(Vec::from(&b"7"[..]))), (Vec::from(&b"description"[..]), Json::Bool(true)), (Vec::from(&b"tools"[..]), Json::String(Vec::from(&b"x"[..])))]))));
    pj("req_of_11", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"namespace"[..]))), (Vec::from(&b"description"[..]), Json::Null), (Vec::from(&b"tools"[..]), Json::Array(vec![]))]))));
    pj("req_of_12", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"namespace"[..]))), (Vec::from(&b"tools"[..]), Json::Array(vec![Json::String(Vec::from(&b"s"[..])), Json::Number(Vec::from(&b"42"[..])), Json::Null, Json::Array(vec![]), Json::Bool(true)]))]))));
    pj("req_of_13", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"namespace"[..]))), (Vec::from(&b"tools"[..]), Json::Object(vec![(Vec::from(&b"name"[..]), Json::String(Vec::from(&b"x"[..])))]))]))));
    pj("req_of_14", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Object(vec![(Vec::from(&b"name"[..]), Json::Number(Vec::from(&b"7"[..]))), (Vec::from(&b"description"[..]), Json::Array(vec![])), (Vec::from(&b"inputSchema"[..]), Json::Null), (Vec::from(&b"async"[..]), Json::String(Vec::from(&b"yes"[..])))]))));
    pj("req_of_15", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Object(vec![(Vec::from(&b"inputSchema"[..]), Json::String(Vec::from(&b"schema"[..]))), (Vec::from(&b"async"[..]), Json::Number(Vec::from(&b"0"[..])))]))));
    pj("req_of_16", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Object(vec![(Vec::from(&b"inputSchema"[..]), Json::Bool(false)), (Vec::from(&b"async"[..]), Json::Null)]))));
    pj("req_of_17", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"tool"[..]))), (Vec::from(&b"name"[..]), Json::String(Vec::from(&b"t"[..]))), (Vec::from(&b"extra"[..]), Json::Number(Vec::from(&b"1"[..]))), (Vec::from(&b"tools"[..]), Json::Array(vec![Json::Object(vec![(Vec::from(&b"name"[..]), Json::String(Vec::from(&b"ignored"[..])))])]))]))));
    pj("req_of_18", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"namespace"[..]))), (Vec::from(&b"name"[..]), Json::String(Vec::from(&b"ns"[..]))), (Vec::from(&b"inputSchema"[..]), Json::Number(Vec::from(&b"9"[..]))), (Vec::from(&b"async"[..]), Json::Bool(true)), (Vec::from(&b"tools"[..]), Json::Array(vec![]))]))));
    pj("req_of_19", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"namespace"[..]))), (Vec::from(&b"type"[..]), Json::String(Vec::from(&b"tool"[..]))), (Vec::from(&b"name"[..]), Json::String(Vec::from(&b"ns"[..]))), (Vec::from(&b"description"[..]), Json::String(Vec::from(&b"d"[..]))), (Vec::from(&b"inputSchema"[..]), Json::Number(Vec::from(&b"1"[..]))), (Vec::from(&b"tools"[..]), Json::Array(vec![]))]))));
    pj("req_of_20", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"tool"[..]))), (Vec::from(&b"type"[..]), Json::String(Vec::from(&b"namespace"[..]))), (Vec::from(&b"name"[..]), Json::String(Vec::from(&b"t"[..]))), (Vec::from(&b"tools"[..]), Json::Array(vec![Json::Object(vec![])]))]))));
    pj("req_of_21", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Object(vec![(Vec::from(&b"name"[..]), Json::String(Vec::from(&b"first"[..]))), (Vec::from(&b"name"[..]), Json::String(Vec::from(&b"second"[..]))), (Vec::from(&b"async"[..]), Json::Bool(true)), (Vec::from(&b"async"[..]), Json::Bool(false))]))));
    pj("req_of_22", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Object(vec![(Vec::from(&b"async"[..]), Json::Bool(false)), (Vec::from(&b"async"[..]), Json::String(Vec::from(&b"x"[..])))]))));
    pj("req_of_23", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Object(vec![(Vec::from(&b"async"[..]), Json::String(Vec::from(&b"x"[..]))), (Vec::from(&b"async"[..]), Json::Bool(true))]))));
    pj("req_of_24", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"namespace"[..]))), (Vec::from(&b"description"[..]), Json::Null), (Vec::from(&b"description"[..]), Json::String(Vec::from(&b"d2"[..]))), (Vec::from(&b"tools"[..]), Json::Array(vec![]))]))));
    pj("req_of_25", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"namespace"[..]))), (Vec::from(&b"description"[..]), Json::String(Vec::from(&b"d1"[..]))), (Vec::from(&b"description"[..]), Json::Null), (Vec::from(&b"tools"[..]), Json::Array(vec![]))]))));
    pj("req_of_26", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"namespace"[..]))), (Vec::from(&b"tools"[..]), Json::String(Vec::from(&b"x"[..]))), (Vec::from(&b"tools"[..]), Json::Array(vec![Json::Object(vec![(Vec::from(&b"name"[..]), Json::String(Vec::from(&b"later"[..])))])]))]))));
    pj("req_of_27", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"namespace"[..]))), (Vec::from(&b"tools"[..]), Json::Array(vec![Json::Object(vec![(Vec::from(&b"name"[..]), Json::String(Vec::from(&b"first"[..])))])])), (Vec::from(&b"tools"[..]), Json::Array(vec![]))]))));
    pj("req_of_28", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Object(vec![(Vec::from(&b"inputSchema"[..]), Json::Number(Vec::from(&b"1"[..]))), (Vec::from(&b"inputSchema"[..]), Json::Number(Vec::from(&b"2"[..])))]))));
    pj("req_of_29", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"namespace"[..]))), (Vec::from(&b"name"[..]), Json::Number(Vec::from(&b"7"[..]))), (Vec::from(&b"name"[..]), Json::String(Vec::from(&b"later"[..])))]))));
    pj("req_of_30", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Object(vec![(Vec::from(&b"description"[..]), Json::String(Vec::from(&b"d1"[..]))), (Vec::from(&b"description"[..]), Json::String(Vec::from(&b"d2"[..])))]))));
    pj("req_of_31", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::String(Vec::from(&b"str"[..])))));
    pj("req_of_32", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Number(Vec::from(&b"42"[..])))));
    pj("req_of_33", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Null)));
    pj("req_of_34", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Array(vec![Json::Number(Vec::from(&b"1"[..])), Json::Number(Vec::from(&b"2"[..]))]))));
    pj("req_of_35", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Bool(true))));
    pj("req_of_36", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Bool(false))));
    pj("req_of_37", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::String(Vec::from(&b""[..])))));
    pj("req_of_38", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"namespace"[..]))), (Vec::from(&b"name"[..]), Json::String(Vec::from(&b"\xc3\xa9"[..]))), (Vec::from(&b"tools"[..]), Json::Array(vec![Json::Object(vec![(Vec::from(&b"name"[..]), Json::String(Vec::from(&b"a\"b\\c"[..])))])]))]))));
    pj("req_roundtrip_0", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&rq::tool_entry_to_json(&rq::ToolEntry::Tool { name: Vec::from(&b"search"[..]), description: Vec::from(&b"Search things"[..]), input_schema: Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"object"[..]))), (Vec::from(&b"properties"[..]), Json::Object(vec![(Vec::from(&b"q"[..]), Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"string"[..])))]))])), (Vec::from(&b"required"[..]), Json::Array(vec![Json::String(Vec::from(&b"q"[..]))]))]), async_: Some(true) }))));
    pj("req_roundtrip_1", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&rq::tool_entry_to_json(&rq::ToolEntry::Namespace { name: Vec::from(&b""[..]), description: Some(Vec::from(&b""[..])), tools: vec![rq::ToolEntry::Namespace { name: Vec::from(&b"x"[..]), description: None, tools: vec![rq::ToolEntry::Namespace { name: Vec::from(&b"y"[..]), description: Some(Vec::from(&b"yd"[..])), tools: vec![] }] }] }))));
    pj("req_roundtrip_2", &rq::tool_entry_to_json(&rq::tool_entry_of_json(&rq::tool_entry_to_json(&rq::ToolEntry::Namespace { name: Vec::from(&b"root"[..]), description: Some(Vec::from(&b"root ns"[..])), tools: vec![rq::ToolEntry::Tool { name: Vec::from(&b"search"[..]), description: Vec::from(&b"Search things"[..]), input_schema: Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"object"[..]))), (Vec::from(&b"properties"[..]), Json::Object(vec![(Vec::from(&b"q"[..]), Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"string"[..])))]))])), (Vec::from(&b"required"[..]), Json::Array(vec![Json::String(Vec::from(&b"q"[..]))]))]), async_: Some(true) }, rq::ToolEntry::Namespace { name: Vec::from(&b"inner"[..]), description: None, tools: vec![rq::ToolEntry::Tool { name: Vec::from(&b"deep"[..]), description: Vec::from(&b""[..]), input_schema: Json::Object(vec![]), async_: Some(false) }, rq::ToolEntry::Namespace { name: Vec::from(&b"leaf"[..]), description: Some(Vec::from(&b""[..])), tools: vec![] }] }, rq::ToolEntry::Tool { name: Vec::from(&b"plain"[..]), description: Vec::from(&b"p"[..]), input_schema: Json::Null, async_: None }] }))));
    match rq::tool_choice_of_string(b"auto") {
        Ok(c) => {
            let mut out = Vec::from(&b"Ok:"[..]);
            out.extend_from_slice(&crate::json::to_string(&rq::tool_choice_to_json(&c)));
            p("req_choice_0", &out);
        }
        Err(e) => {
            let mut out = Vec::from(&b"Err:"[..]);
            out.extend_from_slice(&e);
            p("req_choice_0", &out);
        }
    }
    match rq::tool_choice_of_string(b"none") {
        Ok(c) => {
            let mut out = Vec::from(&b"Ok:"[..]);
            out.extend_from_slice(&crate::json::to_string(&rq::tool_choice_to_json(&c)));
            p("req_choice_1", &out);
        }
        Err(e) => {
            let mut out = Vec::from(&b"Err:"[..]);
            out.extend_from_slice(&e);
            p("req_choice_1", &out);
        }
    }
    match rq::tool_choice_of_string(b"required") {
        Ok(c) => {
            let mut out = Vec::from(&b"Ok:"[..]);
            out.extend_from_slice(&crate::json::to_string(&rq::tool_choice_to_json(&c)));
            p("req_choice_2", &out);
        }
        Err(e) => {
            let mut out = Vec::from(&b"Err:"[..]);
            out.extend_from_slice(&e);
            p("req_choice_2", &out);
        }
    }
    match rq::tool_choice_of_string(b"Auto") {
        Ok(c) => {
            let mut out = Vec::from(&b"Ok:"[..]);
            out.extend_from_slice(&crate::json::to_string(&rq::tool_choice_to_json(&c)));
            p("req_choice_3", &out);
        }
        Err(e) => {
            let mut out = Vec::from(&b"Err:"[..]);
            out.extend_from_slice(&e);
            p("req_choice_3", &out);
        }
    }
    match rq::tool_choice_of_string(b"AUTO") {
        Ok(c) => {
            let mut out = Vec::from(&b"Ok:"[..]);
            out.extend_from_slice(&crate::json::to_string(&rq::tool_choice_to_json(&c)));
            p("req_choice_4", &out);
        }
        Err(e) => {
            let mut out = Vec::from(&b"Err:"[..]);
            out.extend_from_slice(&e);
            p("req_choice_4", &out);
        }
    }
    match rq::tool_choice_of_string(b" auto") {
        Ok(c) => {
            let mut out = Vec::from(&b"Ok:"[..]);
            out.extend_from_slice(&crate::json::to_string(&rq::tool_choice_to_json(&c)));
            p("req_choice_5", &out);
        }
        Err(e) => {
            let mut out = Vec::from(&b"Err:"[..]);
            out.extend_from_slice(&e);
            p("req_choice_5", &out);
        }
    }
    match rq::tool_choice_of_string(b"auto ") {
        Ok(c) => {
            let mut out = Vec::from(&b"Ok:"[..]);
            out.extend_from_slice(&crate::json::to_string(&rq::tool_choice_to_json(&c)));
            p("req_choice_6", &out);
        }
        Err(e) => {
            let mut out = Vec::from(&b"Err:"[..]);
            out.extend_from_slice(&e);
            p("req_choice_6", &out);
        }
    }
    match rq::tool_choice_of_string(b"") {
        Ok(c) => {
            let mut out = Vec::from(&b"Ok:"[..]);
            out.extend_from_slice(&crate::json::to_string(&rq::tool_choice_to_json(&c)));
            p("req_choice_7", &out);
        }
        Err(e) => {
            let mut out = Vec::from(&b"Err:"[..]);
            out.extend_from_slice(&e);
            p("req_choice_7", &out);
        }
    }
    match rq::tool_choice_of_string(b"tool") {
        Ok(c) => {
            let mut out = Vec::from(&b"Ok:"[..]);
            out.extend_from_slice(&crate::json::to_string(&rq::tool_choice_to_json(&c)));
            p("req_choice_8", &out);
        }
        Err(e) => {
            let mut out = Vec::from(&b"Err:"[..]);
            out.extend_from_slice(&e);
            p("req_choice_8", &out);
        }
    }
    match rq::tool_choice_of_string(b"my_tool") {
        Ok(c) => {
            let mut out = Vec::from(&b"Ok:"[..]);
            out.extend_from_slice(&crate::json::to_string(&rq::tool_choice_to_json(&c)));
            p("req_choice_9", &out);
        }
        Err(e) => {
            let mut out = Vec::from(&b"Err:"[..]);
            out.extend_from_slice(&e);
            p("req_choice_9", &out);
        }
    }
    match rq::tool_choice_of_string(b"a\"b") {
        Ok(c) => {
            let mut out = Vec::from(&b"Ok:"[..]);
            out.extend_from_slice(&crate::json::to_string(&rq::tool_choice_to_json(&c)));
            p("req_choice_10", &out);
        }
        Err(e) => {
            let mut out = Vec::from(&b"Err:"[..]);
            out.extend_from_slice(&e);
            p("req_choice_10", &out);
        }
    }
    match rq::tool_choice_of_string(b"a\\b") {
        Ok(c) => {
            let mut out = Vec::from(&b"Ok:"[..]);
            out.extend_from_slice(&crate::json::to_string(&rq::tool_choice_to_json(&c)));
            p("req_choice_11", &out);
        }
        Err(e) => {
            let mut out = Vec::from(&b"Err:"[..]);
            out.extend_from_slice(&e);
            p("req_choice_11", &out);
        }
    }
    match rq::tool_choice_of_string(b"a\nb") {
        Ok(c) => {
            let mut out = Vec::from(&b"Ok:"[..]);
            out.extend_from_slice(&crate::json::to_string(&rq::tool_choice_to_json(&c)));
            p("req_choice_12", &out);
        }
        Err(e) => {
            let mut out = Vec::from(&b"Err:"[..]);
            out.extend_from_slice(&e);
            p("req_choice_12", &out);
        }
    }
    match rq::tool_choice_of_string(b"a\rb") {
        Ok(c) => {
            let mut out = Vec::from(&b"Ok:"[..]);
            out.extend_from_slice(&crate::json::to_string(&rq::tool_choice_to_json(&c)));
            p("req_choice_13", &out);
        }
        Err(e) => {
            let mut out = Vec::from(&b"Err:"[..]);
            out.extend_from_slice(&e);
            p("req_choice_13", &out);
        }
    }
    match rq::tool_choice_of_string(b"a\tb") {
        Ok(c) => {
            let mut out = Vec::from(&b"Ok:"[..]);
            out.extend_from_slice(&crate::json::to_string(&rq::tool_choice_to_json(&c)));
            p("req_choice_14", &out);
        }
        Err(e) => {
            let mut out = Vec::from(&b"Err:"[..]);
            out.extend_from_slice(&e);
            p("req_choice_14", &out);
        }
    }
    match rq::tool_choice_of_string(b"a\x08b") {
        Ok(c) => {
            let mut out = Vec::from(&b"Ok:"[..]);
            out.extend_from_slice(&crate::json::to_string(&rq::tool_choice_to_json(&c)));
            p("req_choice_15", &out);
        }
        Err(e) => {
            let mut out = Vec::from(&b"Err:"[..]);
            out.extend_from_slice(&e);
            p("req_choice_15", &out);
        }
    }
    match rq::tool_choice_of_string(b"a\x0cb") {
        Ok(c) => {
            let mut out = Vec::from(&b"Ok:"[..]);
            out.extend_from_slice(&crate::json::to_string(&rq::tool_choice_to_json(&c)));
            p("req_choice_16", &out);
        }
        Err(e) => {
            let mut out = Vec::from(&b"Err:"[..]);
            out.extend_from_slice(&e);
            p("req_choice_16", &out);
        }
    }
    match rq::tool_choice_of_string(b"a\x0bb") {
        Ok(c) => {
            let mut out = Vec::from(&b"Ok:"[..]);
            out.extend_from_slice(&crate::json::to_string(&rq::tool_choice_to_json(&c)));
            p("req_choice_17", &out);
        }
        Err(e) => {
            let mut out = Vec::from(&b"Err:"[..]);
            out.extend_from_slice(&e);
            p("req_choice_17", &out);
        }
    }
    match rq::tool_choice_of_string(b"a\x7fb") {
        Ok(c) => {
            let mut out = Vec::from(&b"Ok:"[..]);
            out.extend_from_slice(&crate::json::to_string(&rq::tool_choice_to_json(&c)));
            p("req_choice_18", &out);
        }
        Err(e) => {
            let mut out = Vec::from(&b"Err:"[..]);
            out.extend_from_slice(&e);
            p("req_choice_18", &out);
        }
    }
    match rq::tool_choice_of_string(b"a\x01b") {
        Ok(c) => {
            let mut out = Vec::from(&b"Ok:"[..]);
            out.extend_from_slice(&crate::json::to_string(&rq::tool_choice_to_json(&c)));
            p("req_choice_19", &out);
        }
        Err(e) => {
            let mut out = Vec::from(&b"Err:"[..]);
            out.extend_from_slice(&e);
            p("req_choice_19", &out);
        }
    }
    match rq::tool_choice_of_string(b"a\xffb") {
        Ok(c) => {
            let mut out = Vec::from(&b"Ok:"[..]);
            out.extend_from_slice(&crate::json::to_string(&rq::tool_choice_to_json(&c)));
            p("req_choice_20", &out);
        }
        Err(e) => {
            let mut out = Vec::from(&b"Err:"[..]);
            out.extend_from_slice(&e);
            p("req_choice_20", &out);
        }
    }
    match rq::tool_choice_of_string(b"\xc3\xa9") {
        Ok(c) => {
            let mut out = Vec::from(&b"Ok:"[..]);
            out.extend_from_slice(&crate::json::to_string(&rq::tool_choice_to_json(&c)));
            p("req_choice_21", &out);
        }
        Err(e) => {
            let mut out = Vec::from(&b"Err:"[..]);
            out.extend_from_slice(&e);
            p("req_choice_21", &out);
        }
    }
    match rq::tool_choice_of_string(b"a b") {
        Ok(c) => {
            let mut out = Vec::from(&b"Ok:"[..]);
            out.extend_from_slice(&crate::json::to_string(&rq::tool_choice_to_json(&c)));
            p("req_choice_22", &out);
        }
        Err(e) => {
            let mut out = Vec::from(&b"Err:"[..]);
            out.extend_from_slice(&e);
            p("req_choice_22", &out);
        }
    }
    match rq::tool_choice_of_string(b"a'b") {
        Ok(c) => {
            let mut out = Vec::from(&b"Ok:"[..]);
            out.extend_from_slice(&crate::json::to_string(&rq::tool_choice_to_json(&c)));
            p("req_choice_23", &out);
        }
        Err(e) => {
            let mut out = Vec::from(&b"Err:"[..]);
            out.extend_from_slice(&e);
            p("req_choice_23", &out);
        }
    }
    match rq::tool_choice_of_string(b"%S") {
        Ok(c) => {
            let mut out = Vec::from(&b"Ok:"[..]);
            out.extend_from_slice(&crate::json::to_string(&rq::tool_choice_to_json(&c)));
            p("req_choice_24", &out);
        }
        Err(e) => {
            let mut out = Vec::from(&b"Err:"[..]);
            out.extend_from_slice(&e);
            p("req_choice_24", &out);
        }
    }
    match rq::tool_choice_of_string(b"{ type: \"tool\" }") {
        Ok(c) => {
            let mut out = Vec::from(&b"Ok:"[..]);
            out.extend_from_slice(&crate::json::to_string(&rq::tool_choice_to_json(&c)));
            p("req_choice_25", &out);
        }
        Err(e) => {
            let mut out = Vec::from(&b"Err:"[..]);
            out.extend_from_slice(&e);
            p("req_choice_25", &out);
        }
    }
    match rq::tool_choice_of_string(b"none\x00x") {
        Ok(c) => {
            let mut out = Vec::from(&b"Ok:"[..]);
            out.extend_from_slice(&crate::json::to_string(&rq::tool_choice_to_json(&c)));
            p("req_choice_26", &out);
        }
        Err(e) => {
            let mut out = Vec::from(&b"Err:"[..]);
            out.extend_from_slice(&e);
            p("req_choice_26", &out);
        }
    }
    match rq::tool_choice_of_string(b"required\x00") {
        Ok(c) => {
            let mut out = Vec::from(&b"Ok:"[..]);
            out.extend_from_slice(&crate::json::to_string(&rq::tool_choice_to_json(&c)));
            p("req_choice_27", &out);
        }
        Err(e) => {
            let mut out = Vec::from(&b"Err:"[..]);
            out.extend_from_slice(&e);
            p("req_choice_27", &out);
        }
    }
    match rq::tool_choice_of_string(b"\x00") {
        Ok(c) => {
            let mut out = Vec::from(&b"Ok:"[..]);
            out.extend_from_slice(&crate::json::to_string(&rq::tool_choice_to_json(&c)));
            p("req_choice_28", &out);
        }
        Err(e) => {
            let mut out = Vec::from(&b"Err:"[..]);
            out.extend_from_slice(&e);
            p("req_choice_28", &out);
        }
    }
    match rq::tool_choice_of_string(b"~") {
        Ok(c) => {
            let mut out = Vec::from(&b"Ok:"[..]);
            out.extend_from_slice(&crate::json::to_string(&rq::tool_choice_to_json(&c)));
            p("req_choice_29", &out);
        }
        Err(e) => {
            let mut out = Vec::from(&b"Err:"[..]);
            out.extend_from_slice(&e);
            p("req_choice_29", &out);
        }
    }
    match rq::tool_choice_of_string(b" ") {
        Ok(c) => {
            let mut out = Vec::from(&b"Ok:"[..]);
            out.extend_from_slice(&crate::json::to_string(&rq::tool_choice_to_json(&c)));
            p("req_choice_30", &out);
        }
        Err(e) => {
            let mut out = Vec::from(&b"Err:"[..]);
            out.extend_from_slice(&e);
            p("req_choice_30", &out);
        }
    }
    pj("req_choiceto_0", &rq::tool_choice_to_json(&rq::ToolChoice::Auto));
    pj("req_choiceto_1", &rq::tool_choice_to_json(&rq::ToolChoice::NoneChoice));
    pj("req_choiceto_2", &rq::tool_choice_to_json(&rq::ToolChoice::Required));
    pj("req_choiceto_3", &rq::tool_choice_to_json(&rq::ToolChoice::ToolNamed(Vec::from(&b"search"[..]))));
    pj("req_choiceto_4", &rq::tool_choice_to_json(&rq::ToolChoice::ToolNamed(Vec::from(&b""[..]))));
    pj("req_choiceto_5", &rq::tool_choice_to_json(&rq::ToolChoice::ToolNamed(Vec::from(&b"\xc3\xa9 \"x\" \\"[..]))));
    pj("req_result_0", &rq::tool_result_value(None, &Json::String(Vec::from(&b"hi"[..]))));
    pj("req_result_1", &rq::tool_result_value(None, &Json::String(Vec::from(&b""[..]))));
    pj("req_result_2", &rq::tool_result_value(None, &Json::Number(Vec::from(&b"1"[..]))));
    pj("req_result_3", &rq::tool_result_value(None, &Json::Null));
    pj("req_result_4", &rq::tool_result_value(None, &Json::Bool(false)));
    pj("req_result_5", &rq::tool_result_value(None, &Json::Array(vec![Json::String(Vec::from(&b"x"[..]))])));
    pj("req_result_6", &rq::tool_result_value(None, &Json::Object(vec![(Vec::from(&b"k"[..]), Json::String(Vec::from(&b"v"[..])))])));
    pj("req_result_7", &rq::tool_result_value(Some(b"json".as_slice()), &Json::String(Vec::from(&b"hi"[..]))));
    pj("req_result_8", &rq::tool_result_value(Some(b"text".as_slice()), &Json::Number(Vec::from(&b"1"[..]))));
    pj("req_result_9", &rq::tool_result_value(Some(b"".as_slice()), &Json::String(Vec::from(&b"hi"[..]))));
    pj("req_result_10", &rq::tool_result_value(Some(b"error-text".as_slice()), &Json::Null));
    pj("req_result_11", &rq::tool_result_value(Some(b"text".as_slice()), &Json::String(Vec::from(&b"already"[..]))));
    pj("req_part_0", &rq::tool_result_part(b"call_1", b"search", None, &Json::String(Vec::from(&b"found"[..]))));
    pj("req_part_1", &rq::tool_result_part(b"call_2", b"search", None, &Json::Object(vec![(Vec::from(&b"hits"[..]), Json::Number(Vec::from(&b"3"[..])))])));
    pj("req_part_2", &rq::tool_result_part(b"", b"", None, &Json::Null));
    pj("req_part_3", &rq::tool_result_part(b"id", b"tool", Some(b"json".as_slice()), &Json::String(Vec::from(&b"typed"[..]))));
    pj("req_part_4", &rq::tool_result_part(b"\xc3\xa9", b"t", Some(b"".as_slice()), &Json::Array(vec![])));
    pj("req_part_5", &rq::tool_result_part(b"call_3", b"calc", Some(b"text".as_slice()), &Json::Number(Vec::from(&b"42"[..]))));
    pj("req_text_0", &rq::text_part(None, b"hello"));
    pj("req_text_1", &rq::text_part(None, b""));
    pj("req_text_2", &rq::text_part(Some(b"ephemeral".as_slice()), b"cached"));
    pj("req_text_3", &rq::text_part(Some(b"".as_slice()), b"empty cache type"));
    pj("req_text_4", &rq::text_part(Some(b"5m".as_slice()), b"\xc3\xa9\xe2\x82\xac"));
    pj("req_text_5", &rq::text_part(None, b"line1\nline2 \"q\""));
    p("req_msg_0", &msg_s(&rq::user_message(b"hello")));
    p("req_msg_1", &msg_s(&rq::user_message(b"")));
    p("req_msg_2", &msg_s(&rq::assistant_message(b"hi there")));
    p("req_msg_3", &msg_s(&rq::assistant_message(b"\xc3\xa9")));
    p("req_msg_4", &msg_s(&rq::system_message(vec![rq::text_part(None, b"be terse"), rq::text_part(Some(b"ephemeral".as_slice()), b"ctx")])));
    p("req_msg_5", &msg_s(&rq::system_message(vec![])));
    p("req_msg_6", &msg_s(&rq::tool_message(vec![rq::tool_result_part(b"c1", b"search", None, &Json::String(Vec::from(&b"found"[..]))), rq::tool_result_part(b"c2", b"calc", Some(b"json".as_slice()), &Json::Number(Vec::from(&b"42"[..])))])));
    p("req_msg_7", &msg_s(&rq::tool_message(vec![])));
    p("req_msg_8", &msg_s(&rq::system_message(vec![Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"image"[..]))), (Vec::from(&b"url"[..]), Json::String(Vec::from(&b"x"[..])))])])));
    show_req("req_req_none", &rq::make_request(rq::MakeRequestParams { model_id: Vec::from(&b"m"[..]), provider: Vec::from(&b"p"[..]), system: None, prompt: None, messages: vec![], tools: vec![], tool_choice: None, max_tokens: None, temperature: None, native: None, http: None, model_options: None, model_compatibility: None }));
    show_req("req_req_full", &rq::make_request(rq::MakeRequestParams { model_id: Vec::from(&b"gpt-x"[..]), provider: Vec::from(&b"openai"[..]), system: Some(Vec::from(&b"sys"[..])), prompt: Some(Vec::from(&b"hi"[..])), messages: vec![rq::user_message(b"first"), rq::assistant_message(b"second")], tools: vec![rq::ToolEntry::Tool { name: Vec::from(&b"search"[..]), description: Vec::from(&b"Search"[..]), input_schema: Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"object"[..]))), (Vec::from(&b"properties"[..]), Json::Object(vec![(Vec::from(&b"q"[..]), Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"string"[..])))]))])), (Vec::from(&b"required"[..]), Json::Array(vec![Json::String(Vec::from(&b"q"[..]))]))]), async_: Some(true) }, rq::ToolEntry::Namespace { name: Vec::from(&b"ns"[..]), description: None, tools: vec![] }], tool_choice: Some(rq::ToolChoice::ToolNamed(Vec::from(&b"search"[..]))), max_tokens: Some(42), temperature: Some(-0.0), native: Some(Json::Number(Vec::from(&b"1"[..]))), http: Some(Json::String(Vec::from(&b"h"[..]))), model_options: Some(Json::Bool(true)), model_compatibility: Some(Json::Null) }));
    show_req("req_req_promptonly", &rq::make_request(rq::MakeRequestParams { model_id: Vec::from(&b""[..]), provider: Vec::from(&b""[..]), system: None, prompt: Some(Vec::from(&b""[..])), messages: vec![], tools: vec![], tool_choice: None, max_tokens: None, temperature: None, native: None, http: None, model_options: None, model_compatibility: None }));
    show_req("req_req_sysonly", &rq::make_request(rq::MakeRequestParams { model_id: Vec::from(&b"m"[..]), provider: Vec::from(&b"p"[..]), system: Some(Vec::from(&b"only system"[..])), prompt: None, messages: vec![], tools: vec![], tool_choice: Some(rq::ToolChoice::Auto), max_tokens: Some(0), temperature: Some(0.5), native: None, http: None, model_options: None, model_compatibility: None }));
    show_req("req_req_msgonly", &rq::make_request(rq::MakeRequestParams { model_id: Vec::from(&b"m2"[..]), provider: Vec::from(&b"p2"[..]), system: None, prompt: None, messages: vec![rq::system_message(vec![rq::text_part(None, b"update")]), rq::tool_message(vec![rq::tool_result_part(b"c1", b"t", None, &Json::String(Vec::from(&b"r"[..])))])], tools: vec![rq::ToolEntry::Namespace { name: Vec::from(&b"root"[..]), description: Some(Vec::from(&b"root ns"[..])), tools: vec![rq::ToolEntry::Tool { name: Vec::from(&b"search"[..]), description: Vec::from(&b"Search things"[..]), input_schema: Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"object"[..]))), (Vec::from(&b"properties"[..]), Json::Object(vec![(Vec::from(&b"q"[..]), Json::Object(vec![(Vec::from(&b"type"[..]), Json::String(Vec::from(&b"string"[..])))]))])), (Vec::from(&b"required"[..]), Json::Array(vec![Json::String(Vec::from(&b"q"[..]))]))]), async_: Some(true) }, rq::ToolEntry::Namespace { name: Vec::from(&b"inner"[..]), description: None, tools: vec![rq::ToolEntry::Tool { name: Vec::from(&b"deep"[..]), description: Vec::from(&b""[..]), input_schema: Json::Object(vec![]), async_: Some(false) }, rq::ToolEntry::Namespace { name: Vec::from(&b"leaf"[..]), description: Some(Vec::from(&b""[..])), tools: vec![] }] }, rq::ToolEntry::Tool { name: Vec::from(&b"plain"[..]), description: Vec::from(&b"p"[..]), input_schema: Json::Null, async_: None }] }], tool_choice: Some(rq::ToolChoice::NoneChoice), max_tokens: None, temperature: Some(2.0), native: Some(Json::Null), http: None, model_options: None, model_compatibility: None }));
    show_req("req_req_order", &rq::make_request(rq::MakeRequestParams { model_id: Vec::from(&b"m"[..]), provider: Vec::from(&b"p"[..]), system: Some(Vec::from(&b""[..])), prompt: Some(Vec::from(&b"last"[..])), messages: vec![rq::user_message(b"a"), rq::user_message(b"b")], tools: vec![], tool_choice: Some(rq::ToolChoice::Required), max_tokens: Some(-5), temperature: Some(-1.25), native: None, http: None, model_options: None, model_compatibility: Some(Json::Object(vec![(Vec::from(&b"x"[..]), Json::Number(Vec::from(&b"1"[..])))])) }));
    show_req("req_req_big", &rq::make_request(rq::MakeRequestParams { model_id: Vec::from(&b"m"[..]), provider: Vec::from(&b"p"[..]), system: None, prompt: Some(Vec::from(&b"x"[..])), messages: vec![], tools: vec![], tool_choice: Some(rq::ToolChoice::ToolNamed(Vec::from(&b""[..]))), max_tokens: Some(4611686018427387903), temperature: Some(1e300), native: None, http: Some(Json::Object(vec![(Vec::from(&b"headers"[..]), Json::Object(vec![(Vec::from(&b"a"[..]), Json::String(Vec::from(&b"b"[..])))]))])), model_options: None, model_compatibility: None }));
    show_req("req_req_tempneg", &rq::make_request(rq::MakeRequestParams { model_id: Vec::from(&b"m"[..]), provider: Vec::from(&b"p"[..]), system: None, prompt: None, messages: vec![], tools: vec![], tool_choice: None, max_tokens: Some(1), temperature: Some(-0.5), native: None, http: None, model_options: None, model_compatibility: None }));
}
