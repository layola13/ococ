(* par779: serve model.default speed-model selection.

   Original (read-only text, ~/workspace/opencode):
   core/src/model.ts read() disables a speed model in byProvider
   when its experimental.speed.base is missing or not enabled
   ("A model's speeds are offered only while the model is:
   whatever disabled or removed the model ... did not name its
   speeds"), before Model.default resolves the configured
   defaultModel, then the most recent unarchived top-level
   Session's model, then the first available text model -- each
   through enabled(), which reads that same byProvider map.
   handlers/model.ts model.default serves exactly that.
   The gap: ococ Models_catalog.available_models already drops
   such speed models (speed_offered), but default_model's
   enabled() only checks the model's own enabled flag, so a
   configured or recent speed model whose base was disabled or
   removed is still selected as the default even though
   model.list no longer offers it.
   Clone is 2.5.1-era text vs the 2.6.6 alignment target;
   selection shape is derived from that text, not from a
   dual-serve capture.
   Failures are collected so the red count shows. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let model id ~released ?(enabled = true) ?speed () =
  {
    (Models_catalog.empty_model "acme" id) with
    Models_catalog.released;
    enabled;
    speed;
  }

let catalog ~base =
  let fast =
    model "base-fast" ~released:300. ~speed:("base", "fast", true) ()
  in
  let other = model "other" ~released:200. () in
  let plain = model "plain" ~released:50. () in
  let models =
    match base with
    | `Enabled -> model "base" ~released:100. () :: fast :: other :: [ plain ]
    | `Disabled ->
        model "base" ~released:100. ~enabled:false ()
        :: fast :: other :: [ plain ]
    | `Missing -> fast :: other :: [ plain ]
  in
  [
    {
      Models_catalog.provider = Models_catalog.empty_provider "acme";
      models;
      environment = [];
    };
  ]

let ref_of text =
  match Model_ref.parse text with
  | Ok ref -> Some ref
  | Error _ -> None

let selected catalog ~configured ~recent =
  Option.map
    (fun (m : Models_catalog.model_info) -> m.id)
    (Models_catalog.default_model catalog ~configured ~recent)

let () =
  let fast_ref = ref_of "acme/base-fast" in
  (* Base disabled: the speed model is not offered, so neither
     the configured nor the recent selection may pick it; the
     first available text model wins instead. *)
  check "configured speed, base disabled"
    (selected (catalog ~base:`Disabled) ~configured:fast_ref ~recent:None
     = Some "other");
  check "recent speed, base disabled"
    (selected (catalog ~base:`Disabled) ~configured:None
       ~recent:(Some ("acme", "base-fast"))
     = Some "other");
  (* Base removed entirely: same, base lookup misses. *)
  check "configured speed, base missing"
    (selected (catalog ~base:`Missing) ~configured:fast_ref ~recent:None
     = Some "other");
  check "recent speed, base missing"
    (selected (catalog ~base:`Missing) ~configured:None
       ~recent:(Some ("acme", "base-fast"))
     = Some "other");
  (* Controls: base enabled keeps the speed model selectable. *)
  check "configured speed, base enabled"
    (selected (catalog ~base:`Enabled) ~configured:fast_ref ~recent:None
     = Some "base-fast");
  check "recent speed, base enabled"
    (selected (catalog ~base:`Enabled) ~configured:None
       ~recent:(Some ("acme", "base-fast"))
     = Some "base-fast");
  (* A disabled configured model still falls through to recent,
     and an ordinary configured model still wins over recent. *)
  check "configured disabled falls to recent"
    (selected (catalog ~base:`Disabled) ~configured:(ref_of "acme/base")
       ~recent:(Some ("acme", "plain"))
     = Some "plain");
  check "configured ordinary wins over recent speed"
    (selected (catalog ~base:`Disabled) ~configured:(ref_of "acme/plain")
       ~recent:(Some ("acme", "base-fast"))
     = Some "plain");
  (* No selection at all: first available text model, speed
     model already excluded from available. *)
  check "fallback excludes unoffered speed"
    (selected (catalog ~base:`Disabled) ~configured:None ~recent:None
     = Some "other");
  check "fallback with base enabled picks newest available"
    (selected (catalog ~base:`Enabled) ~configured:None ~recent:None
     = Some "base-fast");
  if !failures <> [] then begin
    Printf.eprintf "par779: %d/%d failed: %s\n" (List.length !failures)
      !total
      (String.concat ", " (List.rev !failures));
    exit 1
  end;
  Printf.printf "par779 ok %d checks\n" !total
