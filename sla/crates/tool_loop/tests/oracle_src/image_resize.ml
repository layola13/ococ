(* Narrow face of lib/image_resize.ml: normalize_bytes scripted
   on the byte content ("BAD" undecodable, "UNAVAIL" no resizer,
   "BIG" oversize, anything else passes through unchanged);
   omitted_note verbatim. *)

type limits = { max_bytes : int }

let default_limits = { max_bytes = 5 * 1024 * 1024 }

type size_error = { bytes : int }

type error =
  | Resizer_unavailable
  | Decode_error of string (* resource *)
  | Size_error of size_error

let normalize_bytes ~limits ~resource ~mime bytes =
  ignore limits;
  if bytes = "BAD" then Error (Decode_error resource)
  else if bytes = "UNAVAIL" then Error Resizer_unavailable
  else if bytes = "BIG" then Error (Size_error { bytes = 99999999 })
  else Ok (mime, bytes)

let omitted_note ~count = function
  | Decode_error _ ->
      Printf.sprintf "[%d image%s omitted: could not be decoded.]" count
        (if count = 1 then "" else "s")
  | Size_error _ ->
      Printf.sprintf
        "[%d image%s omitted: could not be resized below the image size \
         limit.]"
        count
        (if count = 1 then "" else "s")
  | Resizer_unavailable -> ""
