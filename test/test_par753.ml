(* par753: serve reference.list source description/hidden
   PublicSource strip.
   Original (read-only text, ~/workspace/opencode, clone 2.5.1 vs
   aligned 2.6.6): reference.list success is
   Location.response(Schema.Array(PublicInfo))
   (protocol/src/groups/reference.ts). PublicInfo is
   Reference.Info fields (schema/src/reference.ts: name, path,
   description?, hidden?, source) with source replaced by
   PublicSource: PublicLocalSource/PublicGitSource are
   LocalSource/GitSource minus description and hidden. So the
   top level keeps description/hidden, the nested source never
   carries them, and a schema encode drops any other excess.
   Adjacent faces inventoried: session info/messages/inbox
   Public strips landed par749-par752; permission.request.list
   and permission.saved.list DB rows are rebuilt in shape;
   project.list is parked by the user and untouched here.
   The true gap: Server_seed.references builds the internal
   Info shape with description/hidden duplicated into source
   (the config registration in cli.ml reads them back out of
   source to build Reference.source), and reference.list served
   that seeded row verbatim through the generic crud list, so
   every config reference with a description or hidden flag
   echoed the internal source fields. Only the HTTP list
   response shapes; the seeded/internal encoding keeps them.
   A row too malformed to shape rides verbatim except its
   source still loses description/hidden, same caliber as the
   par751 move payload. Schema-derived, not a dual-serve
   capture. Failures are collected so the red count shows. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let () =
  let mktemp prefix =
    let path = Filename.temp_file prefix "" in
    Sys.remove path;
    Unix.mkdir path 0o755;
    path
  in
  let root = mktemp "par753root" in
  Unix.putenv "HOME" root;
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:root ~project_id:"proj_753"
      ~version:"2.6.6" store
  in
  let call method_ path =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "%s %s HTTP/1.1\r\nhost: localhost\r\n\
              content-type: application/json\r\ncontent-length: 0\r\n\r\n"
             method_ path)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_handlers.handler ctx) request
  in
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
  (* Seeded rows in the internal Info shape Server_seed builds,
     plus excess a schema encode would drop. Source description
     sentinels differ from the top-level ones so a leak is
     visible in the raw body. *)
  let local_row =
    Json.Object
      [
        ("name", Json.String "docs");
        ("path", Json.String "/proj/docs");
        ("description", Json.String "top docs");
        ("hidden", Json.Bool true);
        ("extraTop", Json.String "drop-top");
        ( "source",
          Json.Object
            [
              ("type", Json.String "local");
              ("path", Json.String "/proj/docs");
              ("description", Json.String "source docs secret");
              ("hidden", Json.Bool true);
              ("extraSource", Json.String "drop-source");
            ] );
      ]
  in
  let git_row =
    Json.Object
      [
        ("name", Json.String "lib");
        ("path", Json.String "/data/repos/github.com/acme/lib@main");
        ("description", Json.String "top lib");
        ("hidden", Json.Bool false);
        ( "source",
          Json.Object
            [
              ("type", Json.String "git");
              ("repository", Json.String "https://github.com/acme/lib.git");
              ("branch", Json.String "main");
              ("description", Json.String "source lib secret");
              ("hidden", Json.Bool false);
              ("extraSource", Json.String "drop-git-source");
            ] );
      ]
  in
  let bare_row =
    Json.Object
      [
        ("name", Json.String "bare");
        ("path", Json.String "/proj/bare");
        ( "source",
          Json.Object
            [
              ("type", Json.String "local");
              ("path", Json.String "/proj/bare");
            ] );
      ]
  in
  let wrong_typed_row =
    Json.Object
      [
        ("name", Json.String "typed");
        ("path", Json.String "/data/repos/github.com/acme/typed");
        ("description", Json.Number "7");
        ("hidden", Json.String "yes");
        ( "source",
          Json.Object
            [
              ("type", Json.String "git");
              ("repository", Json.String "https://github.com/acme/typed.git");
              ("branch", Json.Number "3");
              ("description", Json.String "source typed secret");
            ] );
      ]
  in
  (* Too malformed to shape (no path): rides verbatim except the
     source still loses description/hidden. *)
  let malformed_row =
    Json.Object
      [
        ("name", Json.String "broken");
        ("extraTop", Json.String "keep-broken");
        ( "source",
          Json.Object
            [
              ("type", Json.String "local");
              ("path", Json.String "/proj/broken");
              ("description", Json.String "source broken secret");
              ("hidden", Json.Bool true);
              ("extraSource", Json.String "keep-broken-source");
            ] );
      ]
  in
  let rows = [ local_row; git_row; bare_row; wrong_typed_row; malformed_row ] in
  Server_gap.seed Server_gap.default_state "reference" rows;
  let resp = call "GET" "/api/reference" in
  let body = parse resp.body in
  let data =
    match field "data" body with
    | Some (Json.Array items) -> items
    | _ -> []
  in
  let nth i = try List.nth data i with _ -> Json.Object [] in
  let source_of item =
    match field "source" item with Some source -> source | None -> Json.Object []
  in
  check "status and envelope"
    (resp.status = 200 && List.length data = 5
    && field "location" body <> None);
  check "local PublicInfo shape"
    (keys (nth 0) = [ "name"; "path"; "description"; "hidden"; "source" ]
    && field "description" (nth 0) = Some (Json.String "top docs")
    && field "hidden" (nth 0) = Some (Json.Bool true)
    && keys (source_of (nth 0)) = [ "type"; "path" ]);
  check "git PublicInfo shape"
    (keys (nth 1) = [ "name"; "path"; "description"; "hidden"; "source" ]
    && keys (source_of (nth 1)) = [ "type"; "repository"; "branch" ]
    && field "branch" (source_of (nth 1)) = Some (Json.String "main"));
  check "bare row no invented optionals"
    (keys (nth 2) = [ "name"; "path"; "source" ]
    && keys (source_of (nth 2)) = [ "type"; "path" ]);
  check "wrong-typed optionals dropped"
    (keys (nth 3) = [ "name"; "path"; "source" ]
    && keys (source_of (nth 3)) = [ "type"; "repository" ]);
  check "malformed verbatim minus source internal fields"
    (keys (nth 4) = [ "name"; "extraTop"; "source" ]
    && field "extraTop" (nth 4) = Some (Json.String "keep-broken")
    && keys (source_of (nth 4)) = [ "type"; "path"; "extraSource" ]);
  check "raw body carries no source internal fields or excess"
    (not (contains resp.body "secret")
    && not (contains resp.body "drop-")
    && contains resp.body "top docs");
  check "seeded rows not mutated"
    (!(Server_gap.collection Server_gap.default_state "reference") = rows);
  (* The internal encoding keeps source description/hidden: the
     config registration reads them back out of source. *)
  let entries =
    [
      Config_load.Document
        {
          path = Some "/proj/opencode.json";
          info =
            {
              Config.empty with
              extra =
                [
                  ( "references",
                    Json.Object
                      [
                        ( "docs",
                          Json.Object
                            [
                              ("path", Json.String "./docs");
                              ("description", Json.String "Use docs");
                              ("hidden", Json.Bool true);
                            ] );
                      ] );
                ];
            };
        };
    ]
  in
  let internal =
    Server_seed.references ~directory:"/proj" ~home:"/home/u"
      ~repos:"/data/repos" entries
  in
  check "internal encoding keeps source description/hidden"
    (match internal with
    | [ item ] ->
        let source = source_of item in
        field "description" source = Some (Json.String "Use docs")
        && field "hidden" source = Some (Json.Bool true)
        && field "description" item = Some (Json.String "Use docs")
    | _ -> false);
  if !failures <> [] then begin
    Printf.eprintf "par753: %d/%d failed: %s\n" (List.length !failures)
      !total
      (String.concat ", " (List.rev !failures));
    exit 1
  end;
  Printf.printf "par753: %d checks ok\n" !total
