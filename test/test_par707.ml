(* par707 dialogs/connect/model: Go upsell store number spelling
   vs opencode v2.6.6 (source read as text only:
   cli-rs dialogs/go_upsell.rs claim/dont_show_again,
   local/storage.rs read/update, local/jsonc.rs stringify
   number_text).

   Gap fixed: claiming or dismissing the Go offer rewrote the
   stored go-upsell.json with every surviving number in its raw
   file spelling. The original reads the draft as a serde_json
   Value and writes it through jsonc::stringify: an i64/u64
   integer stays exact (9007199254740993, the u64 maximum), any
   other number writes as its f64 in JS spelling (1e2 -> 100,
   1.50 -> 1.5, -0 -> 0, an integer past u64/i64 as its
   double), object keys keep insertion order, and a number
   past the f64 range fails the serde read so the draft starts
   from the initial {} -- its lastSeenAt/dontShow do not gate
   the offer either. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par707: " ^ name)

let parse text =
  match Json.parse text with
  | Ok json -> json
  | Error _ -> failwith ("par707: unparseable fixture " ^ text)

let claim text =
  Tui_screens.go_upsell_claim_json ~now_ms:2000. (parse text)
  |> Json.to_string

let dismiss text =
  Tui_screens.go_upsell_dont_show_json (parse text) |> Json.to_string

let () =
  check "float spellings write as JS doubles"
    (claim {|{"a":1e2,"b":1.50,"c":-0,"d":0.0000001,"e":1e21}|}
     = {|{"a":100,"b":1.5,"c":0,"d":1e-7,"e":1e+21,"lastSeenAt":2000}|});
  check "nested numbers normalize too"
    (claim {|{"a":[1e2,{"b":2.500}],"lastSeenAt":1e3}|}
     = {|{"a":[100,{"b":2.5}],"lastSeenAt":2000}|});
  check "dismissal respells the kept claim time"
    (dismiss {|{"lastSeenAt":1e3}|}
     = {|{"lastSeenAt":1000,"dontShow":true}|});
  check "i64/u64 integers stay exact, never round through a double"
    (claim
       {|{"a":9007199254740993,"b":18446744073709551615,"c":-9223372036854775808}|}
     = {|{"a":9007199254740993,"b":18446744073709551615,"c":-9223372036854775808,"lastSeenAt":2000}|});
  check "integers past u64/i64 write as their double"
    (claim {|{"a":18446744073709551616,"b":-9223372036854775809}|}
     = {|{"a":18446744073709552000,"b":-9223372036854776000,"lastSeenAt":2000}|});
  check "underflow to zero is a finite double"
    (claim {|{"a":1e-999}|} = {|{"a":0,"lastSeenAt":2000}|});
  check "index-like keys keep insertion order, not JS entry order"
    (claim {|{"10":2e1,"2":1e1,"x":true}|}
     = {|{"10":20,"2":10,"x":true,"lastSeenAt":2000}|});
  check "duplicate unknown key keeps first position, last value"
    (Tui_screens.go_upsell_claim_json ~now_ms:2000.
       (Json.Object
          [
            ("x", Json.Number "1e2");
            ("y", Json.Number "1");
            ("x", Json.Number "3.50");
          ])
     |> Json.to_string
     = {|{"x":3.5,"y":1,"lastSeenAt":2000}|});
  check "a number past f64 fails the read: claim starts over"
    (claim {|{"lastSeenAt":1000,"dontShow":true,"other":1e999}|}
     = {|{"lastSeenAt":2000}|});
  check "a number past f64 fails the read: dismissal starts over"
    (dismiss {|{"lastSeenAt":1000,"other":[1e999]}|}
     = {|{"dontShow":true}|});
  check "a huge integer past f64 fails the read"
    (claim ("{\"other\":1" ^ String.make 400 '0' ^ "}")
     = {|{"lastSeenAt":2000}|});
  check "an unreadable store does not gate the offer"
    (let store =
       Tui_screens.go_upsell_store_of_json
         (parse {|{"lastSeenAt":1000,"dontShow":true,"other":1e999}|})
     in
     store.Tui_screens.last_seen_at = None
     && not store.Tui_screens.dont_show
     && Tui_screens.go_upsell_should_show ~now_ms:2000. store);
  check "lastSeenAt past f64 alone reads as never seen"
    (let store =
       Tui_screens.go_upsell_store_of_json (parse {|{"lastSeenAt":1e999}|})
     in
     store.Tui_screens.last_seen_at = None);
  check "ordinary store still reads as before"
    (let store =
       Tui_screens.go_upsell_store_of_json
         (parse {|{"lastSeenAt":1e3,"dontShow":true,"other":1e2}|})
     in
     store.Tui_screens.last_seen_at = Some 1000.
     && store.Tui_screens.dont_show)
