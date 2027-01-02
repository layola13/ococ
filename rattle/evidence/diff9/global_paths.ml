type t = { log : string; state : string }
let current () = { log = "/fake/log"; state = "/fake/state" }
let of_env getenv =
  { log = "/fake/log";
    state = (match getenv "FAKE_STATE" with Some s -> s | None -> "/fake/state") }
