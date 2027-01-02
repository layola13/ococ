(* par807: serveFile conditional-request priority and
   If-Modified-Since exactness (fs.read through serve_file_bytes).

   Original (read-only text): server/src/handlers/fs.ts
   isNotModified(request, etag, lastModified):
     - when If-None-Match is present (even empty/non-matching)
       it alone decides; If-Modified-Since is never consulted;
     - otherwise 304 iff both dates exist and
       Date.parse(lastModified) <= Date.parse(ifModifiedSince),
       so an unparseable IMS (NaN) never yields 304.
   Date.parse is the JS engine parser, not a strict IMF-fixdate
   parser: month/zone names are case-insensitive, the weekday
   and the seconds are optional, two-digit years pivot at
   49/50 (49 -> 2049, 50 -> 1950), named US zones and numeric
   offsets shift the instant, an unknown zone word is NaN,
   out-of-range day/hour/minute are NaN (day 32, hour 25,
   minute 60) while in-range overflow days normalize
   (30 Feb -> 2 Mar), 24:00:00 is the next midnight, and a
   seconds field above 59 reads as :00.

   The replica already had the INM-over-IMS priority, but its
   HTTP-date parser was strict IMF/RFC850/asctime with the
   zone word ignored, two-digit years always 19xx, and
   mktime normalization of out-of-range fields, so lowercase,
   weekday-less, two-digit-year, offset-zone and fractional
   IMS values missed their 304 while day-32/hour-25/
   minute-60/unknown-zone values wrongly produced one.
   Failures are collected so the red count shows. *)

open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name condition =
  incr total;
  if not condition then failures := name :: !failures

let () =
  let dir = Filename.temp_file "par807-" "" in
  Unix.unlink dir;
  Unix.mkdir dir 0o755;
  let path = Filename.concat dir "clip.bin" in
  let oc = open_out_bin path in
  output_string oc "0123456789";
  close_out oc;
  (* Sat, 02 Jan 2027 00:00:00 GMT, fractional mtime so the
     second-granular last-modified is exercised. *)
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
  check "last-modified second-granular"
    (header plain "last-modified" = Some "Sat, 02 Jan 2027 00:00:00 GMT");
  let expect name headers status =
    let r = call headers in
    check (name ^ " status") (r.status = status);
    if status = 304 then check (name ^ " empty body") (r.body = "")
    else check (name ^ " whole body") (r.body = "0123456789")
  in
  let ims value = "if-modified-since: " ^ value ^ "\r\n" in
  (* Priority: a present If-None-Match decides alone. *)
  expect "inm mismatch + ims future"
    ("if-none-match: \"stale\"\r\n" ^ ims "Sun, 03 Jan 2027 00:00:00 GMT")
    200;
  expect "inm match + ims past"
    ("if-none-match: " ^ etag ^ "\r\n" ^ ims "Fri, 01 Jan 2027 00:00:00 GMT")
    304;
  expect "inm empty + ims future"
    ("if-none-match:\r\n" ^ ims "Sun, 03 Jan 2027 00:00:00 GMT")
    200;
  expect "inm star + ims past"
    ("if-none-match: *\r\n" ^ ims "Fri, 01 Jan 2027 00:00:00 GMT")
    304;
  (* IMS alone: not-older-than, NaN never matches. *)
  expect "ims exact" (ims "Sat, 02 Jan 2027 00:00:00 GMT") 304;
  expect "ims future" (ims "Sun, 03 Jan 2027 00:00:00 GMT") 304;
  expect "ims one second before" (ims "Fri, 01 Jan 2027 23:59:59 GMT") 200;
  expect "ims garbage" (ims "not-a-date") 200;
  expect "ims empty" (ims "") 200;
  (* Date.parse leniency the strict parser missed. *)
  expect "ims lowercase" (ims "sat, 02 jan 2027 00:00:00 gmt") 304;
  expect "ims no weekday" (ims "02 Jan 2027 00:00:00 GMT") 304;
  expect "ims no space after comma" (ims "Sat,02 Jan 2027 00:00:00 GMT") 304;
  expect "ims full month" (ims "Sat, 02 January 2027 00:00:00 GMT") 304;
  expect "ims two-digit year 27" (ims "Sat, 02 Jan 27 00:00:00 GMT") 304;
  expect "ims rfc850 two-digit year"
    (ims "Saturday, 02-Jan-27 00:00:00 GMT") 304;
  expect "ims two-digit year 49 pivots 2049"
    (ims "Sat, 02 Jan 49 00:00:00 GMT") 304;
  expect "ims two-digit year 50 pivots 1950"
    (ims "Sat, 02 Jan 50 00:00:00 GMT") 200;
  (* asctime carries no zone, so it is local time; use a
     day ahead so it is not-older in any timezone. *)
  expect "ims asctime" (ims "Sun Jan 03 00:00:00 2027") 304;
  expect "ims hh:mm no seconds" (ims "Sat, 02 Jan 2027 00:00 GMT") 304;
  expect "ims fractional seconds"
    (ims "Sat, 02 Jan 2027 00:00:00.500 GMT") 304;
  expect "ims iso fractional" (ims "2027-01-02T00:00:00.500Z") 304;
  expect "ims 24:00 previous day" (ims "Fri, 01 Jan 2027 24:00:00 GMT") 304;
  expect "ims 30 feb normalizes" (ims "Tue, 30 Feb 2027 00:00:00 GMT") 304;
  expect "ims seconds above 59 reads :00"
    (ims "Sat, 02 Jan 2027 00:00:60 GMT") 304;
  (* Zones shift the instant; unknown zone words are NaN. *)
  expect "ims EST is UTC-5" (ims "Fri, 01 Jan 2027 20:00:00 EST") 304;
  expect "ims -0500 offset" (ims "Fri, 01 Jan 2027 20:00:00 -0500") 304;
  expect "ims +0500 offset before"
    (ims "Sat, 02 Jan 2027 04:00:00 +0500") 200;
  expect "ims GMT+05 before" (ims "Sat, 02 Jan 2027 04:00:00 GMT+05") 200;
  expect "ims UTC zone" (ims "Sat, 02 Jan 2027 00:00:00 UTC") 304;
  expect "ims unknown zone" (ims "Sat, 02 Jan 2027 00:00:00 XYZ") 200;
  expect "ims extra token" (ims "Sat, 02 Jan 2027 00:00:00 GMT extra") 200;
  (* Out-of-range fields are NaN, not mktime-normalized. *)
  expect "ims day 32" (ims "Sat, 32 Jan 2027 00:00:00 GMT") 200;
  expect "ims day 99" (ims "Sat, 99 Jan 2027 00:00:00 GMT") 200;
  expect "ims hour 25" (ims "Sat, 02 Jan 2027 25:00:00 GMT") 200;
  expect "ims minute 60" (ims "Sat, 02 Jan 2027 00:60:00 GMT") 200;
  expect "ims unknown month" (ims "Sat, 02 Foo 2027 00:00:00 GMT") 200;
  if !failures = [] then
    Printf.printf "test_par807 ok (%d checks)\n" !total
  else begin
    Printf.printf "test_par807 FAIL %d/%d: %s\n" (List.length !failures)
      !total
      (String.concat ", " (List.rev !failures));
    exit 1
  end
