open Ocaml_opencode_lib

(* Final-step settlement fold probes F1-F8 (xiaomao 83617 ruling A,
   audit evidence/serve_finalfold_0740/audit.md). Oracle: intermediate
   settlement keeps settled content verbatim; tool_result_json
   (tool_loop.ml) emits type=text for Completed [ToolText] and
   type=error value={error:{type,message},content:[]} for Failed.
   F1/F2/F3/F8 assert the ruled behaviour. F4/F5/F7 pin current
   known divergences (separate ruling, not touched by A). F6 is a
   caller-level divergence (wake vs settle_final) with no fold-level
   probe; it stays registered in the audit. *)

let check name cond =
  if not cond then failwith ("test_finalfold: " ^ name)

let obj fields = Message.Object fields
let str value = Message.String value

let call id =
  Turn.Tool_call
    {
      id;
      name = "read";
      namespace = None;
      input = obj [ ("path", str "hello.txt") ];
      providerExecuted = None;
      native = None;
    }

let result id result =
  Turn.Tool_result
    {
      id;
      name = "read";
      namespace = None;
      result;
      providerExecuted = None;
      native = None;
      metadata = None;
    }

let tools events =
  Turn.content (Turn.fold events)
  |> List.filter_map (function
       | Message.Tool { state; executed; _ } -> Some (state, executed)
       | _ -> None)

let text_result text = obj [ ("type", str "text"); ("value", str text) ]

let () =
  (* F1: final last-step single-text result folds to Completed with
     the text, not Completed []. *)
  (match tools [ call "c1"; result "c1" (text_result "file body") ] with
  | [ (Message.Completed { content; input; _ }, _) ] ->
      check "F1 content" (content = [ Message.ToolText { text = "file body" } ]);
      check "F1 input kept" (input = [ ("path", str "hello.txt") ])
  | _ -> failwith "test_finalfold: F1 shape");
  (* F2: ends-turn tool, same text shape, empty text stays one item. *)
  (match tools [ call "c2"; result "c2" (text_result "") ] with
  | [ (Message.Completed { content; _ }, _) ] ->
      check "F2 empty text item" (content = [ Message.ToolText { text = "" } ])
  | _ -> failwith "test_finalfold: F2 shape");
  (* F3: Failed object form keeps error type/message, no JSON blob. *)
  let failed =
    obj
      [
        ("type", str "error");
        ( "value",
          obj
            [
              ( "error",
                obj
                  [
                    ("type", str "tool.permission");
                    ("message", str "denied by rule");
                  ] );
              ("content", Message.Array []);
            ] );
      ]
  in
  (match tools [ call "c3"; result "c3" failed ] with
  | [ (Message.Error { error; content; input; _ }, _) ] ->
      check "F3 type" (error.Message.type_ = "tool.permission");
      check "F3 message" (error.Message.message = "denied by rule");
      check "F3 content" (content = Some []);
      check "F3 input kept" (input = [ ("path", str "hello.txt") ])
  | _ -> failwith "test_finalfold: F3 shape");
  (* F3b: error content items survive alongside the error. *)
  let failed_with_content =
    obj
      [
        ("type", str "error");
        ( "value",
          obj
            [
              ( "error",
                obj
                  [
                    ("type", str "tool.execution");
                    ("message", str "boom");
                  ] );
              ( "content",
                Message.Array
                  [ obj [ ("type", str "text"); ("text", str "partial") ] ] );
            ] );
      ]
  in
  (match tools [ call "c3b"; result "c3b" failed_with_content ] with
  | [ (Message.Error { error; content; _ }, _) ] ->
      check "F3b message" (error.Message.message = "boom");
      check "F3b content"
        (content = Some [ Message.ToolText { text = "partial" } ])
  | _ -> failwith "test_finalfold: F3b shape");
  (* F3c: legacy string error value still folds as before. *)
  (match
     tools
       [ call "c3c"; result "c3c" (obj [ ("type", str "error"); ("value", str "plain") ]) ]
   with
  | [ (Message.Error { error; content; _ }, _) ] ->
      check "F3c type" (error.Message.type_ = "tool.execution");
      check "F3c message" (error.Message.message = "plain");
      check "F3c content" (content = None)
  | _ -> failwith "test_finalfold: F3c shape");
  (* F4 KNOWN DIVERGENCE (separate ruling): duplicate call ids, the
     second result overwrites the first entry. *)
  (match
     tools
       [
         call "dup";
         result "dup" (text_result "first");
         result "dup" (text_result "second");
       ]
   with
  | [ (Message.Completed { content; _ }, _) ] ->
      check "F4 pin overwrite"
        (content = [ Message.ToolText { text = "second" } ])
  | _ -> failwith "test_finalfold: F4 shape");
  (* F5 KNOWN DIVERGENCE (registered): file name dropped by fold. *)
  let file_result =
    obj
      [
        ("type", str "content");
        ( "value",
          Message.Array
            [
              obj
                [
                  ("type", str "file");
                  ("uri", str "file:///tmp/a.png");
                  ("mime", str "image/png");
                  ("name", str "a.png");
                ];
            ] );
      ]
  in
  (match tools [ call "c5"; result "c5" file_result ] with
  | [ (Message.Completed { content; _ }, _) ] ->
      check "F5 pin name dropped"
        (content
        = [
            Message.ToolFile
              { uri = "file:///tmp/a.png"; mime = "image/png"; name = None };
          ])
  | _ -> failwith "test_finalfold: F5 shape");
  (* F7 KNOWN DIVERGENCE (registered): providerExecuted stripped at
     emit (cli.ml final loop passes None); fold keeps what it gets. *)
  (match tools [ call "c7"; result "c7" (text_result "hosted") ] with
  | [ (_, executed) ] -> check "F7 pin executed none" (executed = None)
  | _ -> failwith "test_finalfold: F7 shape");
  (* F8 control: content-array and bare-string results unchanged. *)
  let content_result =
    obj
      [
        ("type", str "content");
        ( "value",
          Message.Array
            [ obj [ ("type", str "text"); ("text", str "kept") ] ] );
      ]
  in
  (match tools [ call "c8"; result "c8" content_result ] with
  | [ (Message.Completed { content; _ }, _) ] ->
      check "F8 content" (content = [ Message.ToolText { text = "kept" } ])
  | _ -> failwith "test_finalfold: F8 shape");
  (match tools [ call "c8b"; result "c8b" (str "bare") ] with
  | [ (Message.Completed { content; _ }, _) ] ->
      check "F8 bare string" (content = [ Message.ToolText { text = "bare" } ])
  | _ -> failwith "test_finalfold: F8b shape");
  print_endline "test_finalfold ok"
