(* Narrow face of lib/formatter.ml: Tool_loop only calls
   [file]. The face records formatted paths and reports true
   for paths ending in ".fmt" (scripted), false otherwise. *)

type t = { mutable calls : string list }

let create () = { calls = [] }

let file service ?(local = true) filepath =
  ignore local;
  service.calls <- service.calls @ [ filepath ];
  let n = String.length filepath in
  n >= 4 && String.sub filepath (n - 4) 4 = ".fmt"
