(* Multi-file --project sample, unit 2 of 3: formatting over
   Ledger, with a functor-free module dependency the frontend
   must order after ledger. *)

let signed amount =
  if amount >= 0 then Printf.sprintf "+%d" amount
  else Printf.sprintf "%d" amount

let account_line ledger account =
  Printf.sprintf "%s balance=%s entries=%d" account
    (signed (Ledger.balance ledger account))
    (List.length (Ledger.entries_for ledger account))

let statement ledger account =
  let lines =
    Ledger.entries_for ledger account
    |> List.map (fun (entry : Ledger.entry) ->
           Printf.sprintf "  %s %s" (signed entry.amount) entry.memo)
  in
  String.concat "\n" (account_line ledger account :: lines)

let summary ledger =
  let accounts = Ledger.accounts ledger in
  Printf.sprintf "accounts=%d total=%s" (List.length accounts)
    (signed (Ledger.total ledger))
