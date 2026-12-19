(* Multi-file --project sample, unit 3 of 3: driver. *)

let () =
  let ledger =
    Ledger.empty
    |> fun l ->
    Ledger.post l
      { Ledger.account = "cash"; amount = 1000; memo = "opening" }
    |> fun l ->
    Ledger.post l
      { Ledger.account = "cash"; amount = -250; memo = "rent share" }
    |> fun l ->
    Ledger.post l
      { Ledger.account = "savings"; amount = 500; memo = "transfer in" }
    |> fun l ->
    Ledger.post l
      { Ledger.account = "cash"; amount = 125; memo = "refund" }
    |> fun l ->
    Ledger.post l
      { Ledger.account = "savings"; amount = 40; memo = "interest" }
  in
  print_endline (Report.summary ledger);
  List.iter
    (fun account -> print_endline (Report.statement ledger account))
    (Ledger.accounts ledger);
  Printf.printf "missing balance=%d\n" (Ledger.balance ledger "missing")
