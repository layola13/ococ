(* serve experimental.mcp.add config excess-field strip parity.
   Original (read-only text, ~/workspace/opencode, clone 2.5.1 vs
   aligned 2.6.6): protocol/src/groups/mcp.ts mcp.add payload is
   Schema.Struct({ config: Mcp.ServerConfig }); schema/src/mcp.ts
   ServerConfig is the tagged union LocalConfig { type:"local",
   command, cwd?, environment?, disabled?, codemode?, timeout?,
   protocol?, pool? } | RemoteConfig { type:"remote", url,
   headers?, oauth?, identity?, disabled?, codemode?, timeout?,
   protocol?, pool? }, TimeoutConfig { startup?, catalog?,
   execution? }, OAuthConfig { client_id?, client_secret?, scope?,
   callback_port?, redirect_uri?, auth_server_metadata_url? }
   (oauth may also be literal false). No onExcessProperty:"error"
   is configured for HttpApi payload decode, so Effect Schema
   strips excess keys inside config (and nested timeout/oauth,
   and the other variant's fields) whatever their type and yields
   struct fields in schema order; server/handlers/mcp.ts add only
   ever sees the decoded config (service.add(server, config)).
   environment/headers are Record<string,string>: their keys are
   data, never stripped. Failures are collected so the red-probe
   count shows. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let () =
  let dir = Filename.temp_file "serveq38" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  Unix.putenv "HOME" dir;
  let state = Server_gap.make_state ~directory:dir () in
  let seen = ref [] in
  Server_gap.set_mcp_provider state
    {
      Server_gap.mcp_list = (fun _ -> []);
      mcp_add =
        (fun directory server config ->
          seen := (directory, server, Json.to_string config) :: !seen);
      mcp_remove = (fun _ _ -> false);
      mcp_connect = (fun _ _ -> false);
      mcp_disconnect = (fun _ _ -> false);
      mcp_catalog =
        (fun _ ->
          Json.Object
            [ ("resources", Json.Array []); ("templates", Json.Array []) ]);
      mcp_app_resource = (fun _ _ _ -> Error "nope");
      mcp_app_call = (fun _ _ _ _ -> Error "nope");
    };
  let call ?(server = "srv") body =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "PUT /api/experimental/mcp/%s HTTP/1.1\r\nhost: localhost\r\n\
              content-type: application/json\r\ncontent-length: %d\r\n\r\n%s"
             server (String.length body) body)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_gap.handler state) request
  in
  (* A legal add answers 204 and the provider receives exactly the
     decoded config JSON (schema field order, excess stripped). *)
  let expect_add name body expected =
    seen := [];
    let r = call body in
    check
      (Printf.sprintf "%s (got %d %s seen %s)" name r.status r.body
         (match !seen with
          | (_, _, config) :: _ -> config
          | [] -> "<none>"))
      (r.status = 204
      && match !seen with
         | [ (directory, "srv", config) ] ->
             directory = dir && config = expected
         | _ -> false)
  in
  let expect_reject name body =
    seen := [];
    let r = call body in
    check
      (Printf.sprintf "%s (got %d %s)" name r.status r.body)
      (r.status = 400 && !seen = [])
  in
  (* Legal local config, wire order scrambled: every field kept,
     yielded in schema order. Record keys are data. *)
  expect_add "legal local schema order"
    {|{"config":{"pool":true,"protocol":"auto","timeout":{"execution":3000,"startup":1000,"catalog":2000},"codemode":false,"disabled":true,"environment":{"B":"2","A":"1"},"cwd":"/tmp","command":["/bin/true","--x"],"type":"local"}}|}
    {|{"type":"local","command":["/bin/true","--x"],"cwd":"/tmp","environment":{"B":"2","A":"1"},"disabled":true,"codemode":false,"timeout":{"startup":1000,"catalog":2000,"execution":3000},"protocol":"auto","pool":true}|};
  (* Local excess of every JSON type, the remote variant's fields,
     and the legacy enabled key are stripped, not rejected. *)
  expect_add "local excess and cross-variant stripped"
    {|{"config":{"type":"local","command":["/bin/true"],"bogus":"EXCESS","num":42,"flag":true,"nil":null,"nested":{"a":1},"arr":[1],"url":"https://example.com","headers":{"X":"y"},"oauth":{"client_id":"c"},"identity":"id1","enabled":false}}|}
    {|{"type":"local","command":["/bin/true"]}|};
  (* Nested timeout excess stripped whatever its type; known
     timeout fields kept in schema order. *)
  expect_add "timeout excess stripped"
    {|{"config":{"type":"local","command":["/bin/true"],"timeout":{"bogus":"EXCESS","catalog":2000,"other":7,"startup":1000}}}|}
    {|{"type":"local","command":["/bin/true"],"timeout":{"startup":1000,"catalog":2000}}|};
  (* Legal remote config with oauth object, wire order scrambled. *)
  expect_add "legal remote schema order"
    {|{"config":{"pool":false,"protocol":"legacy","timeout":{"startup":500},"codemode":true,"disabled":false,"identity":"id1","oauth":{"auth_server_metadata_url":"https://example.com/meta","redirect_uri":"http://localhost/cb","callback_port":8080,"scope":"read","client_secret":"s3cret","client_id":"cid"},"headers":{"Authorization":"Bearer x"},"url":"https://example.com/mcp","type":"remote"}}|}
    {|{"type":"remote","url":"https://example.com/mcp","headers":{"Authorization":"Bearer x"},"oauth":{"client_id":"cid","client_secret":"s3cret","scope":"read","callback_port":8080,"redirect_uri":"http://localhost/cb","auth_server_metadata_url":"https://example.com/meta"},"identity":"id1","disabled":false,"codemode":true,"timeout":{"startup":500},"protocol":"legacy","pool":false}|};
  (* Remote excess, the local variant's fields, legacy enabled and
     camelCase oauth keys are stripped; snake_case oauth kept. *)
  expect_add "remote excess and cross-variant stripped"
    {|{"config":{"type":"remote","url":"https://example.com/mcp","bogus":"EXCESS","command":["/bin/true"],"cwd":"/tmp","environment":{"A":"1"},"enabled":true,"oauth":{"clientId":"camel","clientSecret":"camel","callbackPort":9999,"redirectUri":"http://x","client_id":"snake","bogusOauth":1}}}|}
    {|{"type":"remote","url":"https://example.com/mcp","oauth":{"client_id":"snake"}}|};
  (* oauth literal false is a legal variant member and survives. *)
  expect_add "remote oauth false kept"
    {|{"config":{"type":"remote","url":"https://example.com/mcp","oauth":false,"bogus":1}}|}
    {|{"type":"remote","url":"https://example.com/mcp","oauth":false}|};
  (* Excess beside config in the payload struct is stripped too. *)
  expect_add "payload excess beside config stripped"
    {|{"bogusTop":"TOP","config":{"type":"local","command":["/bin/true"]},"extra":2}|}
    {|{"type":"local","command":["/bin/true"]}|};
  (* Decode failures still reject before the provider is called,
     excess keys present or not. *)
  expect_reject "local missing command rejected"
    {|{"config":{"type":"local","bogus":1}}|};
  expect_reject "remote url wrong type rejected"
    {|{"config":{"type":"remote","url":42,"bogus":1}}|};
  expect_reject "unknown config type rejected"
    {|{"config":{"type":"bogus","command":["/bin/true"]}}|};
  expect_reject "timeout known field wrong type rejected"
    {|{"config":{"type":"local","command":["/bin/true"],"timeout":{"startup":"soon","bogus":1}}}|};
  expect_reject "oauth known field wrong type rejected"
    {|{"config":{"type":"remote","url":"https://example.com/mcp","oauth":{"callback_port":70000,"bogus":1}}}|};
  if !failures <> [] then (
    Printf.printf "test_serve_mcp_add_config_excess: %d/%d failed: %s\n"
      (List.length !failures) !total
      (String.concat "; " (List.rev !failures));
    exit 1)
  else
    Printf.printf "test_serve_mcp_add_config_excess ok (%d checks)\n" !total
