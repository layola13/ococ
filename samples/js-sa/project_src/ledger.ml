type entry = { account : string; amount : int; memo : string }

type t = entry list

let empty = []

let post ledger entry = entry :: ledger

let balance ledger account =
  List.fold_left
    (fun sum entry ->
      if entry.account = account then sum + entry.amount else sum)
    0 ledger

let accounts ledger =
  ledger
  |> List.map (fun entry -> entry.account)
  |> List.sort_uniq String.compare

let entries_for ledger account =
  ledger
  |> List.filter (fun entry -> entry.account = account)
  |> List.rev

let total ledger =
  List.fold_left (fun sum entry -> sum + entry.amount) 0 ledger
