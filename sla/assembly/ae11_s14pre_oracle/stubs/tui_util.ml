(* AE11-S14-PRE oracle stub: Tui_util.cache_hit_percent copied
   verbatim from lib/tui_util.ml at e5af7620. *)
let cache_hit_percent ~input ~cache_read ~cache_write =
  let read = max 0. cache_read in
  let write = max 0. cache_write in
  let input = max 0. input in
  let prompt = input +. read +. write in
  if prompt <= 0. then None
  else
    let raw = read /. prompt *. 100. in
    if raw >= 99. && raw < 100. then
      Some (Printf.sprintf "%.1f" (Float.floor (raw *. 10.) /. 10.))
    else Some (string_of_int (int_of_float (Float.round raw)))
