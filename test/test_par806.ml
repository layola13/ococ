(* par806: serveFile If-Range exactness (fs.read + machine
   file.read, both through serve_file_bytes).

   Original (read-only text): server/src/handlers/fs.ts
   matchesIfRange(ifRange, etag, lastModified):
     - absent If-Range matches;
     - a value starting with optional ws, optional w/, then a
       quote is an entity-tag and
       only ever compares (weak-stripped) against the etag;
     - anything else is a date and matches only on exact
       equality Date.parse(ifRange) === Date.parse(lastModified)
       (lastModified is the second-granular toUTCString), never
       on "not older than". A future date therefore does NOT
       match, and a quoted date string is an etag, not a date.
   Date.parse also accepts ISO 8601 instants, so an ISO form
   of the same instant matches and a fractional-second ISO
   form does not.

   The replica OR-ed the two branches and used
   floor(mtime) <= parsed-date, so a future If-Range date (and
   a quoted date its lenient parser still read) wrongly kept
   the 206 range, while an ISO-equal date fell back to 200.
   Failures are collected so the red count shows. *)

open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name condition =
  incr total;
  if not condition then failures := name :: !failures

let () =
  let dir = Filename.temp_file "par806-" "" in
  Unix.unlink dir;
  Unix.mkdir dir 0o755;
  let path = Filename.concat dir "clip.bin" in
  let oc = open_out_bin path in
  output_string oc "0123456789";
  close_out oc;
  (* Sat, 02 Jan 2027 00:00:00 GMT, with a fractional mtime so
     the second-granular last-modified is exercised. *)
  Unix.utimes path 1798848000.5 1798848000.5;
  let state = Server_gap.make_state ~directory:dir () in
  let call headers =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "GET /api/fs/read/clip.bin HTTP/1.1\r\nhost: \
              localhost\r\n%scontent-length: 0\r\n\r\n"
             headers)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_gap.handler state) request
  in
  let header (r : Http_server.response) name = List.assoc_opt name r.headers in
  let plain = call "" in
  check "plain status 200" (plain.status = 200);
  let etag = Option.value (header plain "etag") ~default:"" in
  let last_modified =
    Option.value (header plain "last-modified") ~default:""
  in
  check "last-modified second-granular"
    (last_modified = "Sat, 02 Jan 2027 00:00:00 GMT");
  let strong =
    if String.length etag > 2 then String.sub etag 2 (String.length etag - 2)
    else etag
  in
  let ranged if_range =
    let extra =
      match if_range with
      | None -> ""
      | Some value -> "if-range: " ^ value ^ "\r\n"
    in
    call ("range: bytes=2-5\r\n" ^ extra)
  in
  let expect_range name if_range =
    let r = ranged if_range in
    check (name ^ " status 206") (r.status = 206);
    check (name ^ " body slice") (r.body = "2345");
    check (name ^ " content-range")
      (header r "content-range" = Some "bytes 2-5/10")
  in
  let expect_whole name if_range =
    let r = ranged if_range in
    check (name ^ " status 200") (r.status = 200);
    check (name ^ " whole body") (r.body = "0123456789");
    check (name ^ " no content-range") (header r "content-range" = None)
  in
  expect_range "no if-range" None;
  expect_range "weak etag" (Some etag);
  expect_range "strong etag" (Some strong);
  expect_range "lowercase w/ etag" (Some ("w/" ^ strong));
  expect_whole "stale weak etag" (Some "W/\"stale\"");
  expect_whole "stale strong etag" (Some "\"stale\"");
  expect_range "exact last-modified" (Some last_modified);
  (* Exact equality, not "not older": both directions miss. *)
  expect_whole "future date" (Some "Sun, 03 Jan 2027 00:00:00 GMT");
  expect_whole "past date" (Some "Fri, 01 Jan 2027 00:00:00 GMT");
  expect_whole "one second future"
    (Some "Sat, 02 Jan 2027 00:00:01 GMT");
  (* Date.parse ISO 8601 forms of the same instant match. *)
  expect_range "iso equal" (Some "2027-01-02T00:00:00.000Z");
  expect_range "iso offset equal" (Some "2027-01-02T01:00:00+01:00");
  expect_whole "iso fractional not equal"
    (Some "2027-01-02T00:00:00.500Z");
  expect_whole "iso future" (Some "2027-01-03T00:00:00Z");
  (* A quoted date is an entity-tag branch value, never a date. *)
  expect_whole "quoted date" (Some ("\"" ^ last_modified ^ "\""));
  expect_whole "garbage" (Some "not-a-date");
  if !failures = [] then
    Printf.printf "test_par806 ok (%d checks)\n" !total
  else begin
    Printf.printf "test_par806 FAIL %d/%d: %s\n" (List.length !failures)
      !total
      (String.concat ", " (List.rev !failures));
    exit 1
  end
