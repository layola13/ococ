(* priten-rule server part: no hooks, no tools. Counting,
   generation and sending for auto-follow-up （自动追问）
   are host-side (per-session in-memory registry); the
   panel/indicator live in the tui part. The server
   executable stays so the package shape and release gates
   keep working, and the model tool surface / prompt shape
   never change. *)
open Plugin_sdk

let () =
  serve_server
    {
      (default_server ~id:"priten-rule") with
      needs_state = false;
      hooks = [];
      tools = [];
    }
