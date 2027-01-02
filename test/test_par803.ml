(* par803: serve brotli compression + negotiation preference,
   and compression-middleware Vary early-return exactness.
   Original basis (read-only text): server/src/process.ts wraps
   dispatch in HttpMiddleware.compression() (default options);
   Effect's default algorithm preference is ["br", "gzip",
   "deflate"] (zstd opt-in only) and negotiation picks the
   first algorithm in server preference order that the client
   accepts with a positive q-value -- q magnitude and client
   order do not reorder. The transform returns untouched,
   before Vary: Accept-Encoding is set, for 1xx/204/206/304,
   an already-present Content-Encoding (identity stripped),
   Cache-Control: no-transform, an absent/non-compressible
   content type, and empty bodies; Vary: Accept-Encoding is
   set only on responses eligible by status and content type,
   including negotiation/minSize skips. CORS then leaves
   Vary: Origin on the early returns.
   The replica had no brotli compressor: br-only clients stayed
   identity and br+gzip clients took gzip, and handle put
   Accept-Encoding in the Vary of no-transform, already-encoded
   and 204/304 responses. Failures are collected so the red
   count is visible. *)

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

let response ?(status = 200) headers =
  { Http_server.status; headers; body = big }

let json = [ ("content-type", "application/json") ]

let encoding_of out = List.assoc_opt "content-encoding" out.Http_server.headers

let negotiate name accept expected =
  let out =
    Http_server.compress_response
      (request_of ("accept-encoding: " ^ accept ^ "\r\n"))
      (response json)
  in
  check (name ^ " encoding") (encoding_of out = expected)

(* Stored-meta-block brotli parser: WBITS=16 (single 0 bit),
   then uncompressed meta-blocks (ISLAST=0, MNIBBLES=0 for
   4 nibbles, MLEN-1 in 16 bits, ISUNCOMPRESSED=1, byte
   align, raw bytes), ending in a last empty meta-block.
   Returns the recovered payload, or None on any deviation. *)
let brotli_stored_payload body =
  let len = String.length body in
  let pos = ref 0 in
  let bit () =
    if !pos >= len * 8 then raise Exit;
    let byte = Char.code body.[!pos / 8] in
    let value = (byte lsr (!pos mod 8)) land 1 in
    incr pos;
    value
  in
  let bits count =
    let value = ref 0 in
    for i = 0 to count - 1 do
      value := !value lor (bit () lsl i)
    done;
    !value
  in
  try
    if bit () <> 0 then raise Exit;
    let payload = Buffer.create len in
    let rec blocks () =
      if bit () = 1 then begin
        if bit () <> 1 then raise Exit
      end
      else begin
        if bits 2 <> 0 then raise Exit;
        let mlen = bits 16 + 1 in
        if bit () <> 1 then raise Exit;
        while !pos mod 8 <> 0 do
          if bit () <> 0 then raise Exit
        done;
        let start = !pos / 8 in
        if start + mlen > len then raise Exit;
        Buffer.add_substring payload body start mlen;
        pos := (start + mlen) * 8;
        blocks ()
      end
    in
    blocks ();
    Some (Buffer.contents payload)
  with Exit -> None

let served accept resp =
  let handler _request _route _params = Some resp in
  Http_server.handle ~handler
    (request_of ("accept-encoding: " ^ accept ^ "\r\n"))

let vary_of out = List.assoc_opt "vary" out.Http_server.headers

let () =
  (* negotiation: server preference br > gzip > deflate *)
  negotiate "br only" "br" (Some "br");
  negotiate "br+gzip" "br, gzip" (Some "br");
  negotiate "gzip+br" "gzip, br" (Some "br");
  negotiate "br+deflate" "deflate, br" (Some "br");
  negotiate "BR upper" "BR" (Some "br");
  negotiate "br low q beats gzip q1" "br;q=0.5, gzip;q=1" (Some "br");
  negotiate "br q0 falls to gzip" "br;q=0, gzip" (Some "gzip");
  (* par804: a malformed member rejects the whole header,
     so these stay identity instead of falling to gzip *)
  negotiate "br bad q poisons header" "br;q=abc, gzip" None;
  negotiate "br extra param poisons header" "br;x=1, gzip" None;
  negotiate "gzip still" "gzip" (Some "gzip");
  negotiate "deflate still" "deflate" (Some "deflate");
  negotiate "zstd only identity" "zstd" None;
  (* br body is a valid stored brotli stream carrying the
     exact payload, with bounded overhead *)
  let out =
    Http_server.compress_response (request_of "accept-encoding: br\r\n")
      (response json)
  in
  check "br payload roundtrip" (brotli_stored_payload out.body = Some big);
  check "br overhead bounded" (String.length out.body <= String.length big + 16);
  check "br content-length dropped"
    (List.assoc_opt "content-length" out.headers = None);
  (* multi-chunk body roundtrips too *)
  let huge =
    String.init 200_000 (fun i -> Char.chr (33 + (i * 7 mod 90)))
  in
  let out_huge =
    Http_server.compress_response (request_of "accept-encoding: br\r\n")
      { Http_server.status = 200; headers = json; body = huge }
  in
  check "br huge encoding" (encoding_of out_huge = Some "br");
  check "br huge roundtrip" (brotli_stored_payload out_huge.body = Some huge);
  check "br huge overhead bounded"
    (String.length out_huge.body <= String.length huge + 64);
  (* eligibility gates still apply to br *)
  let small =
    Http_server.compress_response (request_of "accept-encoding: br\r\n")
      { Http_server.status = 200; headers = json; body = String.make 100 'a' }
  in
  check "br below minSize identity" (encoding_of small = None);
  let png =
    Http_server.compress_response (request_of "accept-encoding: br\r\n")
      (response [ ("content-type", "image/png") ])
  in
  check "br non-compressible identity" (encoding_of png = None && png.body = big);
  let range =
    Http_server.compress_response (request_of "accept-encoding: br\r\n")
      (response ~status:206
         [ ("content-type", "text/plain"); ("content-range", "bytes 0-4095/8192") ])
  in
  check "br 206 identity" (encoding_of range = None && range.body = big);
  (* handle level: Vary on early returns is Origin only *)
  let no_transform =
    served "gzip"
      (response
         (json @ [ ("cache-control", "private, no-cache, no-transform") ]))
  in
  check "no-transform body raw" (no_transform.body = big);
  check "no-transform vary" (vary_of no_transform = Some "Origin");
  let already =
    served "gzip" (response (json @ [ ("content-encoding", "gzip") ]))
  in
  check "already-encoded body raw" (already.body = big);
  check "already-encoded vary" (vary_of already = Some "Origin");
  let identity =
    served "gzip" (response (json @ [ ("content-encoding", "identity") ]))
  in
  check "identity stripped" (encoding_of identity = None);
  check "identity vary" (vary_of identity = Some "Origin");
  let not_modified = served "gzip" (response ~status:304 json) in
  check "304 vary" (vary_of not_modified = Some "Origin");
  let no_content = served "gzip" (response ~status:204 json) in
  check "204 vary" (vary_of no_content = Some "Origin");
  (* eligible-by-status-and-type skips keep Accept-Encoding *)
  let negotiated_out = served "zstd" (response json) in
  check "negotiation skip vary"
    (vary_of negotiated_out = Some "Origin, Accept-Encoding");
  let below_min =
    served "gzip"
      { Http_server.status = 200; headers = json; body = String.make 100 'a' }
  in
  check "minSize skip vary"
    (vary_of below_min = Some "Origin, Accept-Encoding");
  let br_served = served "br, gzip" (response json) in
  check "handle br encoding" (encoding_of br_served = Some "br");
  check "handle br vary"
    (vary_of br_served = Some "Origin, Accept-Encoding");
  check "handle br roundtrip"
    (brotli_stored_payload br_served.body = Some big);
  if !failures <> [] then
    failwith
      (Printf.sprintf "par803: %d/%d failed: %s"
         (List.length !failures) !total
         (String.concat ", " (List.rev !failures)));
  Printf.printf "par803 ok (%d checks)\n" !total
