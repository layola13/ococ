(* Oracle: lib/fuzzy_accents.ml fold table + fuzzy.ml binary
   search, canonical lines for every cp in sweep ranges. *)
let lookup cp =
  let rec find lo hi =
    if lo > hi then None
    else
      let mid = (lo + hi) / 2 in
      let key, value = Fuzzy_accents.fold.(mid) in
      if cp = key then Some (mid, value)
      else if cp < key then find lo (mid - 1)
      else find (mid + 1) hi
  in
  find 0 (Array.length Fuzzy_accents.fold - 1)

let hex s =
  let b = Buffer.create (String.length s * 2) in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b

let emit cp =
  match lookup cp with
  | Some (idx, v) -> Printf.printf "%d 1 %d %d %s\n" cp idx (String.length v) (if v = "" then "-" else hex v)
  | None -> Printf.printf "%d 0 -1 0 -\n" cp

let () =
  Printf.printf "len %d\n" (Array.length Fuzzy_accents.fold);
  for cp = 0 to 0x2200 do emit cp done;
  List.iter emit [0x212a; 0x212b; 0x212c; 0x3000; 0x10ffff; -1]
