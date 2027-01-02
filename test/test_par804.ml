(* par804: serve Accept-Encoding negotiation exactness --
   wildcard, malformed-member and duplicate-member rules.
   Original basis (read-only text): server/src/process.ts wraps
   dispatch in HttpMiddleware.compression() (default options);
   Effect's internal/compression.ts parseAcceptEncoding splits
   on commas, trims/lowercases each member, normalizes spaces
   around ";", skips empty members, and requires every member
   to match token / token;q=qvalue (token chars
   a-z0-9!#$%&'*+.^_`|~-, qvalue 0[.[0-9]{0,3}] or
   1[.0{0,3}]): any malformed member makes the whole header
   absent. Members go into a Map, so a duplicate coding's
   last member wins. negotiate then walks the server
   preference [br, gzip, deflate] and takes the first whose
   quality -- the explicit member if present, else the "*"
   wildcard member -- is positive.
   The replica parsed per member with exists-semantics: "*"
   never matched (wildcard-only clients stayed identity, an
   explicit br;q=0 beside "*" wrongly refused gzip too), a
   malformed member only dropped itself (br;q=abc, gzip took
   gzip; par803 asserted that), duplicates took any positive
   member (br, br;q=0 still took br), and q=1. was rejected.
   Failures are collected so the red count is visible. *)

open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let request_of headers =
  match
    Http_server.parse_request
      (Printf.sprintf "GET /api/info HTTP/1.1\r\nhost: localhost\r\n%s\r\n"
         headers)
  with
  | Ok request -> request
  | Error message -> failwith message

let big = String.make 4096 'a'

let json = [ ("content-type", "application/json") ]

let encoding_of out = List.assoc_opt "content-encoding" out.Http_server.headers

let negotiate name accept expected =
  let out =
    Http_server.compress_response
      (request_of ("accept-encoding: " ^ accept ^ "\r\n"))
      { Http_server.status = 200; headers = json; body = big }
  in
  check (name ^ " encoding") (encoding_of out = expected)

let accepts name accept coding expected =
  check name
    (Http_server.accepts_encoding
       (request_of ("accept-encoding: " ^ accept ^ "\r\n"))
       coding
    = expected)

let served accept =
  let handler _request _route _params =
    Some { Http_server.status = 200; headers = json; body = big }
  in
  Http_server.handle ~handler
    (request_of ("accept-encoding: " ^ accept ^ "\r\n"))

let () =
  (* wildcard covers codings not explicitly listed *)
  negotiate "wildcard only" "*" (Some "br");
  negotiate "wildcard q" "*;q=0.5" (Some "br");
  negotiate "wildcard q0" "*;q=0" None;
  negotiate "wildcard q0.000" "*;q=0.000" None;
  negotiate "br refused wildcard" "br;q=0, *" (Some "gzip");
  negotiate "br+gzip refused wildcard" "br;q=0, gzip;q=0, *" (Some "deflate");
  negotiate "explicit beats wildcard q0" "*;q=0, gzip" (Some "gzip");
  negotiate "explicit br beats wildcard q0" "*;q=0, br;q=0.5" (Some "br");
  negotiate "identity plus wildcard" "identity, *" (Some "br");
  negotiate "zstd plus wildcard" "zstd, *" (Some "br");
  negotiate "wildcard spaces" " * ; q=0.5 " (Some "br");
  negotiate "wildcard upper Q" "*;Q=0.5" (Some "br");
  (* any malformed member rejects the whole header *)
  negotiate "bad q poisons" "br;q=abc, gzip" None;
  negotiate "extra param poisons" "gzip, br;x=1" None;
  negotiate "space in token poisons" "gzip, foo bar" None;
  negotiate "at in token poisons" "gzip, br@x" None;
  negotiate "q over 1 poisons" "gzip;q=1.5, deflate" None;
  negotiate "space before eq poisons" "gzip; q =0.5, deflate" None;
  negotiate "double q poisons" "gzip;q=0.5;q=0.5, deflate" None;
  negotiate "trailing semicolon poisons" "gzip;, deflate" None;
  (* empty members are skipped, not malformed *)
  negotiate "empty members" ",,gzip,," (Some "gzip");
  negotiate "empty member between" "gzip,,br" (Some "br");
  (* duplicate members: last one wins *)
  negotiate "br then br q0" "br, br;q=0, gzip" (Some "gzip");
  negotiate "br q0 then br" "br;q=0, br" (Some "br");
  negotiate "gzip then gzip q0" "gzip, gzip;q=0" None;
  negotiate "gzip q0 then gzip q" "gzip;q=0, gzip;q=0.5" (Some "gzip");
  negotiate "wildcard q0 then wildcard" "*;q=0, *;q=0.5" (Some "br");
  negotiate "wildcard then wildcard q0" "*, *;q=0" None;
  (* qvalue forms: trailing dot is legal *)
  negotiate "gzip q=1." "gzip;q=1." (Some "gzip");
  negotiate "br q=1." "br;q=1." (Some "br");
  negotiate "gzip q=0." "gzip;q=0." None;
  negotiate "gzip q=0.001" "gzip;q=0.001" (Some "gzip");
  (* accepts_encoding follows the same parse *)
  accepts "accepts wildcard gzip" "*" "gzip" true;
  accepts "accepts br refused beside wildcard" "br;q=0, *" "br" false;
  accepts "accepts gzip beside wildcard" "br;q=0, *" "gzip" true;
  accepts "accepts malformed header" "gzip, br@x" "gzip" false;
  accepts "accepts duplicate last wins" "gzip, gzip;q=0" "gzip" false;
  (* handle level: wildcard compresses, malformed stays
     identity, both keep Accept-Encoding in Vary *)
  let wild = served "*" in
  check "handle wildcard encoding" (encoding_of wild = Some "br");
  check "handle wildcard vary"
    (List.assoc_opt "vary" wild.headers = Some "Origin, Accept-Encoding");
  let poisoned = served "br;q=abc, gzip" in
  check "handle malformed identity" (encoding_of poisoned = None);
  check "handle malformed body raw" (poisoned.body = big);
  check "handle malformed vary"
    (List.assoc_opt "vary" poisoned.headers = Some "Origin, Accept-Encoding");
  if !failures <> [] then
    failwith
      (Printf.sprintf "par804: %d/%d failed: %s"
         (List.length !failures) !total
         (String.concat ", " (List.rev !failures)));
  Printf.printf "par804 ok (%d checks)\n" !total
