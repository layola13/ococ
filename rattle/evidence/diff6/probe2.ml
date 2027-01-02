let raw s t =
  let search = Fuzzy.prepare_search s in
  let partial = Array.make (List.length search.Fuzzy.spaces) Fuzzy.neg in
  match Fuzzy.algorithm search (Fuzzy.prepare t) false false partial with
  | Some f -> Printf.printf "%S %S raw %016Lx %.17g norm %016Lx\n" s t
      (Int64.bits_of_float f) f
      (Int64.bits_of_float (Fuzzy.normalize f))
  | None -> Printf.printf "none\n"
let () =
  raw "opi" "openai";
  raw (String.make 16 'x') (String.make 99 'x')
