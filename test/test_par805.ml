(* par805: serve compression weakens a strong ETag.
   Original basis (read-only text): server/src/process.ts wraps
   dispatch in HttpMiddleware.compression() (default options),
   and HttpPlatform.make wraps every platform compressor in
   Effect internal/compression.ts wrapCompression: when the
   body actually compresses (compressed !== response) it sets
   content-encoding, merges Vary: Accept-Encoding, and if an
   etag header is present and does not start with the exact
   uppercase "W/", rewrites it to "W/" ^ etag -- a compressed
   variant is not byte-identical, so a strong validator must
   not survive. Skips (negotiation, minSize, early returns)
   return the response untouched, etag included. Strong-etag
   routes that can compress: blob content (handlers/blob.ts
   etag = quoted id, download mime may be text/* or json),
   media (handlers/media.ts quoted hash) and the web shell
   (quoted digest, text/html). fs.read's etag is already weak
   and its no-transform keeps it raw anyway.
   The replica compressed those bodies but left the strong
   etag on the wire. Failures are collected so the red count
   is visible. *)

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

let etag_of out = List.assoc_opt "etag" out.Http_server.headers

let encoding_of out = List.assoc_opt "content-encoding" out.Http_server.headers

let compressed accept headers =
  Http_server.compress_response
    (request_of ("accept-encoding: " ^ accept ^ "\r\n"))
    { Http_server.status = 200; headers; body = big }

let () =
  (* strong etag weakens under every negotiated coding *)
  List.iter
    (fun coding ->
      let out = compressed coding (json @ [ ("etag", "\"abc123\"") ]) in
      check (coding ^ " encoding") (encoding_of out = Some coding);
      check (coding ^ " strong etag weakened")
        (etag_of out = Some "W/\"abc123\""))
    [ "br"; "gzip"; "deflate" ];
  (* already weak (exact uppercase W/) stays as-is *)
  let weak = compressed "gzip" (json @ [ ("etag", "W/\"abc123\"") ]) in
  check "weak etag encoding" (encoding_of weak = Some "gzip");
  check "weak etag unchanged" (etag_of weak = Some "W/\"abc123\"");
  (* startsWith("W/") is case-sensitive: a lowercase w/ tag is
     not recognized as weak and gains the prefix verbatim *)
  let lower = compressed "gzip" (json @ [ ("etag", "w/\"abc123\"") ]) in
  check "lowercase w/ etag prefixed" (etag_of lower = Some "W/w/\"abc123\"");
  (* an unquoted etag value is prefixed the same way *)
  let bare = compressed "gzip" (json @ [ ("etag", "abc123") ]) in
  check "bare etag prefixed" (etag_of bare = Some "W/abc123");
  (* no etag header: none is invented *)
  let none = compressed "gzip" json in
  check "no etag stays absent" (etag_of none = None);
  check "no etag still compresses" (encoding_of none = Some "gzip");
  (* skips keep the strong etag: negotiation refusal *)
  let refused = compressed "zstd" (json @ [ ("etag", "\"abc123\"") ]) in
  check "negotiation skip identity" (encoding_of refused = None);
  check "negotiation skip etag strong" (etag_of refused = Some "\"abc123\"");
  (* below minSize *)
  let small =
    Http_server.compress_response
      (request_of "accept-encoding: gzip\r\n")
      {
        Http_server.status = 200;
        headers = json @ [ ("etag", "\"abc123\"") ];
        body = String.make 100 'a';
      }
  in
  check "minSize skip identity" (encoding_of small = None);
  check "minSize skip etag strong" (etag_of small = Some "\"abc123\"");
  (* non-compressible content type *)
  let png =
    compressed "gzip"
      [ ("content-type", "image/png"); ("etag", "\"abc123\"") ]
  in
  check "png identity" (encoding_of png = None && png.body = big);
  check "png etag strong" (etag_of png = Some "\"abc123\"");
  (* no-transform early return *)
  let no_transform =
    compressed "gzip"
      (json
      @ [
          ("cache-control", "private, no-cache, no-transform");
          ("etag", "\"abc123\"");
        ])
  in
  check "no-transform identity" (encoding_of no_transform = None);
  check "no-transform etag strong"
    (etag_of no_transform = Some "\"abc123\"");
  (* already encoded *)
  let already =
    compressed "gzip"
      (json @ [ ("content-encoding", "gzip"); ("etag", "\"abc123\"") ])
  in
  check "already-encoded etag strong" (etag_of already = Some "\"abc123\"");
  (* handle level: a blob-content-shaped response (strong etag,
     text mime, immutable cache) weakens and keeps its Vary *)
  let handler _request _route _params =
    Some
      {
        Http_server.status = 200;
        headers =
          [
            ("content-type", "text/plain; charset=utf-8");
            ("cache-control", "private, max-age=31536000, immutable");
            ("etag", "\"blob42\"");
            ("accept-ranges", "bytes");
          ];
        body = big;
      }
  in
  let served =
    Http_server.handle ~handler
      (request_of "accept-encoding: gzip\r\n")
  in
  check "handle blob encoding" (encoding_of served = Some "gzip");
  check "handle blob etag weakened" (etag_of served = Some "W/\"blob42\"");
  check "handle blob vary"
    (List.assoc_opt "vary" served.headers
     = Some "Origin, Accept-Encoding");
  if !failures <> [] then
    failwith
      (Printf.sprintf "par805: %d/%d failed: %s" (List.length !failures)
         !total
         (String.concat ", " (List.rev !failures)));
  Printf.printf "par805 ok (%d checks)\n" !total
