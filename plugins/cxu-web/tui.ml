(* cxu-web compatibility shim (user 2027-01-01: cxu
   front-end AND back-end both live in the cxu plugin
   package, /cxu-web command included). This package only
   overwrites pre-move installs so the old tui part cannot
   double-register /cxu-web beside the cxu package's; it
   registers no commands and no indicator. Safe to delete
   the installed directory once the cxu package is current. *)
open Plugin_sdk

let () =
  serve_tui
    {
      id = "cxu-web";
      commands = [];
      toasts = [];
      slots = [];
      slot_texts = [];
      on_cleanup = (fun () -> ());
    }
