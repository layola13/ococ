(* serve session.prompt PromptInput nested-struct excess.
   Original (read-only text, ~/workspace/opencode, clone 2.5.1 vs
   aligned 2.6.6): session.prompt payload spreads
   PromptInput.Prompt.fields (protocol/src/groups/session.ts,
   schema/src/prompt-input.ts): text, files
   Array(PromptInput.FileAttachment { uri, source?, name?,
   description?, mention? }), agents
   Array(Prompt.AgentAttachment { name, mention? }), skills
   Array(PromptInput.SkillAttachment { id, mention? }).
   Nested Structs: source is Prompt.FileSource, a tagged union
   { type: "inline" } | { type: "uri", uri } (schema/src/
   prompt.ts), so uri on the inline variant (and any other key
   on either variant) is excess; mention is Prompt.PromptMention
   { start, end, text } on files/agents/skills alike. The stored
   skill attachment is Prompt.SkillAttachment { id, name, text?,
   mention? }, so name/text sent by the client are excess at
   decode and replaced from the registry. metadata is a Record,
   so arbitrary keys inside it are legal. No
   onExcessProperty:"error" is configured for HttpApi payload
   decode, so Effect Schema strips excess keys inside these
   nested Structs whatever their type; core/src/session/
   prompt.ts materializes from the decoded input (source:
   input.source ?? { type: "inline" } for data: URLs, a rebuilt
   { type: "uri", uri } for file: URLs). Agents were already
   normalized to { name, mention { start, end, text } }
   (par167/par178); files source/mention and skills mention
   were copied verbatim. Failures are collected so the
   red-probe count shows. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i = i + n <= h && (String.sub haystack i n = needle || go (i + 1)) in
  n = 0 || go 0

let clean body = not (contains body "EXCESS") && not (contains body "bogus")

let () =
  let dir = Filename.temp_file "serveq45" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  Unix.putenv "HOME" dir;
  let attach = Filename.concat dir "attach.txt" in
  let oc = open_out attach in
  output_string oc "line1\nline2\n";
  close_out oc;
  let store = Session_store.create_store () in
  let skill : Instructions.skill =
    {
      id = "q45-skill";
      name = "q45-skill";
      description = Some "probe";
      autoinvoke = None;
      path = "skill://q45-skill/SKILL.md";
      content = "# Q45\nBody.\n";
      files = [];
      origin_server = None;
    }
  in
  let ctx =
    Server_handlers.make_context ~directory:dir ~project_id:"proj_1"
      ~version:"2.6.6"
      ~skill_registry:(fun ~directory:_ -> [ skill ])
      store
  in
  let call method_ path ?(body = "") () =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "%s %s HTTP/1.1\r\nhost: localhost\r\n\
              content-type: application/json\r\ncontent-length: %d\r\n\r\n%s"
             method_ path (String.length body) body)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_handlers.handler ctx) request
  in
  let sid = "ses_q45prompt00000000000001" in
  let created =
    call "POST" "/api/session" ~body:(Printf.sprintf {|{"id":%S}|} sid) ()
  in
  check
    (Printf.sprintf "create session (got %d %s)" created.status created.body)
    (created.status = 200);
  let prompt body = call "POST" ("/api/session/" ^ sid ^ "/prompt") ~body () in
  (* data: file, inline source carrying the uri variant's field
     plus excess of several JSON types, mention excess, item
     excess incl. stored-shape data/mime; legal name/description
     kept. *)
  let r =
    prompt
      {|{"text":"hi","resume":false,"bogus":"TOPEXCESS","metadata":{"keep":1,"any":{"nested":[1,2]}},"files":[{"uri":"data:text/plain;base64,aGVsbG8=","source":{"type":"inline","uri":"file:///EXCESSURI","bogus":"SOURCEEXCESS","num":42,"flag":true,"nil":null,"nested":{"a":1},"arr":[1]},"name":"a.txt","description":"keep-desc","mention":{"start":0,"end":2,"text":"hi","bogus":"MENTIONEXCESS","flag":true},"bogus":"ITEMEXCESS","data":"evil","mime":"evil"}]}|}
  in
  check
    (Printf.sprintf "prompt data file accepted (got %d %s)" r.status r.body)
    (r.status = 200);
  check
    (Printf.sprintf "prompt data file nested excess stripped (%s)" r.body)
    (clean r.body
    && contains r.body
         "\"files\":[{\"data\":\"aGVsbG8=\",\"mime\":\"text/plain\",\"source\":{\"type\":\"inline\"},\"name\":\"a.txt\",\"description\":\"keep-desc\",\"mention\":{\"start\":0,\"end\":2,\"text\":\"hi\"}}]"
    && contains r.body "\"any\":{\"nested\":[1,2]}");
  (* data: file with a uri-variant source: uri is legal there,
     excess around it is not. *)
  let r =
    prompt
      {|{"text":"hi2","resume":false,"files":[{"uri":"data:text/plain;base64,aGVsbG8=","source":{"type":"uri","uri":"file:///keep-source","bogus":"SOURCEEXCESS","start":9},"mention":{"start":1,"end":3,"text":"hi2","bogus":"MENTIONEXCESS"}}]}|}
  in
  check
    (Printf.sprintf "prompt uri source excess stripped (%d %s)" r.status
       r.body)
    (r.status = 200 && clean r.body
    && contains r.body "\"source\":{\"type\":\"uri\",\"uri\":\"file:///keep-source\"}"
    && contains r.body "\"mention\":{\"start\":1,\"end\":3,\"text\":\"hi2\"}");
  (* file: URL: source is rebuilt by materialization, mention
     must still strip. *)
  let r =
    prompt
      (Printf.sprintf
         {|{"text":"hi3","resume":false,"files":[{"uri":"file://%s","source":{"type":"inline","bogus":"SOURCEEXCESS"},"mention":{"start":0,"end":3,"text":"hi3","bogus":"MENTIONEXCESS","end2":9}}]}|}
         attach)
  in
  check
    (Printf.sprintf "prompt file url mention excess stripped (%d %s)"
       r.status r.body)
    (r.status = 200 && clean r.body
    && contains r.body
         (Printf.sprintf "\"source\":{\"type\":\"uri\",\"uri\":\"file://%s\"}"
            attach)
    && contains r.body "\"mention\":{\"start\":0,\"end\":3,\"text\":\"hi3\"}");
  (* Non-string description is not PromptInput legal shape; it
     must not be stored verbatim. *)
  let r =
    prompt
      {|{"text":"hi4","resume":false,"files":[{"uri":"data:text/plain;base64,aGVsbG8=","description":{"bogus":"DESCEXCESS"},"mention":"MENTIONEXCESS"}]}|}
  in
  check
    (Printf.sprintf "prompt wrong-typed description rejected (%d %s)"
       r.status r.body)
    (r.status = 400 && clean r.body
    && contains r.body "at [\\\"files\\\"][0][\\\"description\\\"]");
  (* Skills: client name/text are excess at decode (registry
     wins), mention excess strips on first and repeat items. *)
  let r =
    prompt
      {|{"text":"@q45-skill go","resume":false,"skills":[{"id":"q45-skill","name":"EXCESSNAME","text":"EXCESSTEXT","bogus":"SKILLEXCESS","mention":{"start":0,"end":10,"text":"@q45-skill","bogus":"MENTIONEXCESS"}},{"id":"q45-skill","bogus":"SKILLEXCESS","mention":{"start":0,"end":10,"text":"@q45-skill","bogus":"MENTIONEXCESS"}}]}|}
  in
  check
    (Printf.sprintf "prompt skills nested excess stripped (%d %s)" r.status
       r.body)
    (r.status = 200 && clean r.body
    && contains r.body "\"id\":\"q45-skill\",\"name\":\"q45-skill\""
    && contains r.body "\"mention\":{\"start\":0,\"end\":10,\"text\":\"@q45-skill\"}");
  (* Agents pin: already normalized (par167/par178). *)
  let r =
    prompt
      {|{"text":"@explore go","resume":false,"agents":[{"name":"explore","bogus":"AGENTEXCESS","source":{"type":"uri","uri":"file:///EXCESSURI"},"mention":{"start":0,"end":8,"text":"@explore","bogus":"MENTIONEXCESS"}}]}|}
  in
  check
    (Printf.sprintf "prompt agents nested excess stripped (%d %s)" r.status
       r.body)
    (r.status = 200 && clean r.body
    && contains r.body
         "\"agents\":[{\"name\":\"explore\",\"mention\":{\"start\":0,\"end\":8,\"text\":\"@explore\"}}]");
  (* Stored rows: the admitted inbox items carry none of the
     excess either. *)
  let e = call "GET" ("/api/session/" ^ sid ^ "/inbox") () in
  check
    (Printf.sprintf "inbox prompt nested excess stripped (%d %s)" e.status
       e.body)
    (e.status = 200 && clean e.body
    && contains e.body "\"source\""
    && contains e.body "q45-skill");
  (* Unknown skill still rejects with nested excess present, and
     a rejected prompt admits nothing new. *)
  let r =
    prompt
      {|{"text":"bad","resume":false,"skills":[{"id":"q45-nope","bogus":"SKILLEXCESS","mention":{"start":0,"end":1,"text":"x","bogus":"MENTIONEXCESS"}}]}|}
  in
  check
    (Printf.sprintf "prompt unknown skill rejected (got %d %s)" r.status
       r.body)
    (r.status = 400 && contains r.body "Skill not found: q45-nope");
  if !failures <> [] then (
    Printf.printf
      "test_serve_session_prompt_nested_excess: %d/%d failed: %s\n"
      (List.length !failures) !total
      (String.concat "; " (List.rev !failures));
    exit 1)
  else
    Printf.printf "test_serve_session_prompt_nested_excess ok (%d checks)\n"
      !total
