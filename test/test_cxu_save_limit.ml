(* cxu save call limit (user 2026-12-29): per-session,
   per-model call counting, trigger at limit-2, in-place
   compaction by default, optional upstream session-id
   rotation. Pure state logic in Save_limit. *)
open Ocaml_opencode_lib

let check name cond =
  if not cond then failwith ("FAIL " ^ name) else Printf.printf "ok %s\n" name

let () =
  check "default limit 80" (Save_limit.default_limit = 80);
  check "threshold limit-2" (Save_limit.threshold 80 = 78);
  check "threshold 5" (Save_limit.threshold 5 = 3);
  check "valid 3" (Save_limit.valid_limit 3);
  check "invalid 2" (not (Save_limit.valid_limit 2));
  check "invalid 0" (not (Save_limit.valid_limit 0));
  let state = Save_limit.create () in
  check "default off" (state.limit = None);
  check "rotate default off" (not state.rotate);
  check "not due when off" (not (Save_limit.due state "mock/expensive"));
  state.limit <- Some 5;
  Save_limit.incr state "mock/expensive";
  Save_limit.incr state "mock/expensive";
  check "count 2" (Save_limit.count_of state "mock/expensive" = 2);
  check "not due at 2/5" (not (Save_limit.due state "mock/expensive"));
  (* per-model: another model has its own tally (switching
     model continues past a per-model cap) *)
  check "other model count 0" (Save_limit.count_of state "mock/other" = 0);
  check "other model not due" (not (Save_limit.due state "mock/other"));
  Save_limit.incr state "mock/expensive";
  check "due at 3/5 (limit-2)" (Save_limit.due state "mock/expensive");
  (* blocked after a failed compaction: no retry burn until
     the setting changes *)
  state.blocked <- true;
  check "blocked not due" (not (Save_limit.due state "mock/expensive"));
  state.blocked <- false;
  (* in-place compaction resets only that model's cycle *)
  Save_limit.incr state "mock/cheap";
  Save_limit.reset_model state "mock/expensive";
  check "reset model" (Save_limit.count_of state "mock/expensive" = 0);
  check "cheap tally kept" (Save_limit.count_of state "mock/cheap" = 1);
  (* upstream rotation resets every model tally *)
  Save_limit.incr state "mock/expensive";
  Save_limit.reset_all state;
  check "reset all expensive" (Save_limit.count_of state "mock/expensive" = 0);
  check "reset all cheap" (Save_limit.count_of state "mock/cheap" = 0);
  check "model key"
    (Save_limit.model_key "mock" "a/b" = "mock/a/b");
  (* generic upstream session id override registry *)
  let registry = Upstream_session.create () in
  check "no override by default"
    (Upstream_session.get registry "ses_a" = None);
  Upstream_session.set registry ~session_id:"ses_a"
    ~upstream_id:"ses_custom";
  check "set override"
    (Upstream_session.get registry "ses_a" = Some "ses_custom");
  let rotated = Upstream_session.rotate registry "ses_a" in
  check "rotate mints fresh ses_ id"
    (rotated <> "ses_custom"
     && String.length rotated > 4
     && String.sub rotated 0 4 = "ses_");
  check "rotate installs override"
    (Upstream_session.get registry "ses_a" = Some rotated);
  check "other session untouched"
    (Upstream_session.get registry "ses_b" = None);
  Upstream_session.clear registry "ses_a";
  check "clear restores real id"
    (Upstream_session.get registry "ses_a" = None);
  print_endline "test_cxu_save_limit: ALL PASS"
