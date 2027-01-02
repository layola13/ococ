(* par794: serve x-opencode-directory header decoding.
   Original basis (read-only text, ~/workspace/opencode;
   alignment baseline v2.6.6, version-diff residual noted):
   server/src/location.ts requestRef and
   handlers/artifact.ts explicitDirectory both decode the
   header with decodeURIComponent inside try/catch, falling
   back to the whole raw header on any failure. So a literal
   '+' stays '+', a malformed escape (%zz, trailing %2)
   leaves the entire header undecoded (earlier valid escapes
   included), and percent-decoded bytes that are not valid
   UTF-8 (%ff, %c3%28, surrogate %ed%a0%80) also fall back
   raw. The form-style percent_decode used before turned '+'
   into a space, partially decoded malformed headers, and
   passed invalid bytes through, resolving a different
   directory than the original.
   Failures are collected so the red-probe count is visible. *)

open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let state = Server_gap.make_state ~directory:"/proj" ()

let request ?(query = []) headers : Http_server.request =
  {
    Http_server.method_ = "GET";
    path = "/api/skill";
    query;
    headers;
    body = "";
  }

let from_header value =
  Server_gap.requested_directory state
    (request [ ("x-opencode-directory", value) ])

let ws_from_header value =
  Server_gap.ws_directory state
    (request [ ("x-opencode-directory", value) ])

let () =
  (* '+' is literal under decodeURIComponent, not a space *)
  check "plus stays literal" (from_header "/tmp/a+b" = "/tmp/a+b");
  check "ws plus stays literal" (ws_from_header "/tmp/a+b" = "/tmp/a+b");
  (* valid escapes still decode *)
  check "space escape decodes" (from_header "/tmp/a%20b" = "/tmp/a b");
  check "plus escape decodes" (from_header "/tmp/%2B" = "/tmp/+");
  check "utf8 escape decodes"
    (from_header "/tmp/caf%C3%A9" = "/tmp/caf\xc3\xa9");
  check "slash escape decodes" (from_header "%2Ftmp%2Fx" = "/tmp/x");
  (* malformed escape: whole header falls back raw, valid
     escapes before it are NOT decoded *)
  check "malformed escape raw" (from_header "/tmp/%41%zz" = "/tmp/%41%zz");
  check "ws malformed escape raw"
    (ws_from_header "/tmp/%41%zz" = "/tmp/%41%zz");
  check "trailing percent raw" (from_header "/tmp/a%" = "/tmp/a%");
  check "short escape raw" (from_header "/tmp/a%2" = "/tmp/a%2");
  (* invalid UTF-8 after decoding: raw fallback *)
  check "invalid byte raw" (from_header "/tmp/%ff" = "/tmp/%ff");
  check "invalid sequence raw" (from_header "/tmp/%c3%28" = "/tmp/%c3%28");
  check "surrogate raw"
    (from_header "/tmp/%ed%a0%80" = "/tmp/%ed%a0%80");
  check "overlong raw" (from_header "/tmp/%c0%af" = "/tmp/%c0%af");
  (* guards: query wins over header, empty header falls back *)
  check "query wins"
    (Server_gap.requested_directory state
       (request
          ~query:[ ("location[directory]", "/other") ]
          [ ("x-opencode-directory", "/tmp/a+b") ])
     = "/other");
  check "empty header default" (from_header "" = "/proj");
  check "no header default"
    (Server_gap.requested_directory state (request []) = "/proj");
  if !failures = [] then
    Printf.printf "par794 ok (%d checks)\n" !total
  else begin
    Printf.printf "par794 FAIL %d/%d\n" (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
