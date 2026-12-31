(* par755: serve model.list/model.default realtime top-level
   parity.
   Original (read-only text, ~/workspace/opencode, clone 2.5.1 vs
   aligned 2.6.6): model.list success is
   Location.response(Array(Model.Info)) (protocol/src/groups/
   model.ts); Model.Info (schema/src/model.ts) carries realtime
   after package and before settings/headers/body, typed
   Realtime Struct {protocol, transports? Array(webrtc|websocket),
   auth? ephemeral|none|direct}. Config ModelConfig
   (schema/src/config/provider.ts) has the same realtime, and
   core config/plugin/provider.ts copies it onto model.realtime
   top-level, never into body.
   The true gap: ococ overlay_model folds config realtime into
   body as body.realtime (the internal voice reader's storage),
   and Models_catalog.model_to_json -- the model.list wire
   encoding -- emitted it inside body verbatim (excess keys and
   all, config normalize keeps unknown realtime keys) with no
   top-level realtime at all. Only the wire encoding shapes;
   stored body.realtime stays for internal readers, and
   model_of_json folds a top-level realtime back into body so
   the catalog cache round-trip keeps working. A body.realtime
   that is not a well-formed Realtime (explicit body config)
   rides verbatim in body, same caliber as par749-par754.
   Schema-derived, not a dual-serve capture. Failures are
   collected so the red count shows. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let () =
  let field name json = Json.find name json in
  let keys json =
    match json with Json.Object fields -> List.map fst fields | _ -> []
  in
  let parse body =
    match Json.parse body with Ok json -> json | Error _ -> Json.Object []
  in
  let contains hay needle =
    let lh = String.length hay and ln = String.length needle in
    let rec go i = i + ln <= lh && (String.sub hay i ln = needle || go (i + 1)) in
    ln = 0 || go 0
  in
  let index_of name json =
    let rec go i = function
      | [] -> -1
      | key :: rest -> if key = name then i else go (i + 1) rest
    in
    go 0 (keys json)
  in
  (* Config overlay the way serve seeds the catalog: known leaves
     deliberately out of schema order, excess sentinel inside
     realtime, a bogus transport, and a real body key beside it. *)
  let model =
    Models_catalog.overlay_model "acme" "voice-1" None
      (parse
         {|{"type":"realtime","package":"@acme/voice",
            "realtime":{"auth":"none","bogus":"drop-rt-sentinel",
                        "protocol":"openai-realtime",
                        "transports":["websocket","bogus-transport"]},
            "body":{"keep":1}}|})
  in
  let wire = Models_catalog.model_to_json model in
  let raw = Json.to_string wire in
  let realtime = field "realtime" wire in
  check "top-level realtime present" (realtime <> None);
  check "realtime keys schema order"
    (match realtime with
     | Some json -> keys json = [ "protocol"; "transports"; "auth" ]
     | None -> false);
  check "realtime protocol"
    (Option.bind realtime (field "protocol")
     = Some (Json.String "openai-realtime"));
  check "realtime transports filtered"
    (Option.bind realtime (field "transports")
     = Some (Json.Array [ Json.String "websocket" ]));
  check "realtime auth"
    (Option.bind realtime (field "auth") = Some (Json.String "none"));
  check "excess sentinel dropped" (not (contains raw "drop-rt-sentinel"));
  check "body keeps real keys only"
    (field "body" wire = Some (Json.Object [ ("keep", Json.Number "1") ]));
  check "realtime after package, before body"
    (index_of "package" wire >= 0
     && index_of "package" wire < index_of "realtime" wire
     && index_of "realtime" wire < index_of "body" wire);
  (* Realtime with no configured body: no body key at all, as the
     original leaves body unset. *)
  let bare =
    Models_catalog.overlay_model "acme" "voice-2" None
      (parse {|{"realtime":{"protocol":"openai-live"}}|})
    |> Models_catalog.model_to_json
  in
  check "bare realtime present"
    (field "realtime" bare
     = Some (Json.Object [ ("protocol", Json.String "openai-live") ]));
  check "bare body omitted" (field "body" bare = None);
  (* Explicit body.realtime that is not a Realtime rides verbatim
     in body; no top-level realtime is invented. *)
  let explicit =
    Models_catalog.overlay_model "acme" "chat-1" None
      (parse {|{"body":{"realtime":"keep-me"}}|})
    |> Models_catalog.model_to_json
  in
  check "explicit body realtime verbatim"
    (field "body" explicit
     = Some (Json.Object [ ("realtime", Json.String "keep-me") ])
     && field "realtime" explicit = None);
  (* Catalog cache round-trip: decode folds top-level realtime
     back into body for the internal voice reader, and the
     re-encode is stable. *)
  (match Models_catalog.model_of_json wire with
   | None -> check "round-trip decodes" false
   | Some decoded ->
       check "round-trip decodes" true;
       check "decoded body realtime for internal reader"
         (match decoded.body with
          | Some body -> (
              match field "realtime" body with
              | Some json ->
                  field "protocol" json
                  = Some (Json.String "openai-realtime")
              | None -> false)
          | None -> false);
       let rewire = Models_catalog.model_to_json decoded in
       check "re-encode realtime stable"
         (field "realtime" rewire = realtime
          && field "body" rewire = field "body" wire));
  if !failures = [] then
    Printf.printf "par755 ok (%d checks)\n" !total
  else begin
    Printf.printf "par755 FAILED %d/%d: %s\n" (List.length !failures) !total
      (String.concat ", " (List.rev !failures));
    exit 1
  end
