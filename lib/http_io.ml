(* Small socket/text helpers shared by the server and by modules that
   only need them (a text-only device build must not link the whole
   Http_server, with its web UI bundle, just to write to an fd). *)

let trim s =
  let len = String.length s in
  let rec start i =
    if i < len && (s.[i] = ' ' || s.[i] = '\t') then start (i + 1) else i
  in
  let rec stop i =
    if i > 0 && (s.[i - 1] = ' ' || s.[i - 1] = '\t' || s.[i - 1] = '\r')
    then stop (i - 1)
    else i
  in
  let a = start 0 and b = stop len in
  if b <= a then "" else String.sub s a (b - a)

let write_all fd s =
  let bytes = Bytes.of_string s in
  let rec go offset =
    if offset < Bytes.length bytes then
      let n = Unix.write fd bytes offset (Bytes.length bytes - offset) in
      go (offset + n)
  in
  go 0
