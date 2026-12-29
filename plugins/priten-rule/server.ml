(* priten-rule server part: shell only (user 2026-12-29).
   No hooks, no tools, no counting, no file access. The
   server executable stays so the package shape and the
   release gates keep working; auto-follow-up （自动追问）
   lands in a later section. *)
open Plugin_sdk

let () =
  serve_server
    {
      (default_server ~id:"priten-rule") with
      needs_state = false;
      hooks = [];
      tools = [];
    }
