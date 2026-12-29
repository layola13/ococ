(* priten auto-follow-up （自动追问， user 2026-12-29, after
   0.1.214): per-session, default off, never persisted. Every
   [interval] completed assistant rounds (default 5) a custom
   cheap model generates one follow-up question from recent
   context and it is sent as a labelled user message for the
   main model to answer. Guardrails: manual input / interrupt
   pauses the round, generation failure sends nothing,
   duplicate questions send nothing, consecutive auto
   follow-ups are capped, compaction/error rounds never
   count (host only records completed turns). This unit test
   pins the pure state machine; bench/priten_auto_check.py
   walks the real TUI flow against a local mock. *)

open Ocaml_opencode_lib

let check name cond =
  if not cond then failwith ("priten-auto: " ^ name)

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let enabled ?(interval = 5) ?(max_consecutive = 3) () =
  let state = Priten_auto.create () in
  Priten_auto.enable state ~provider:"mock" ~model:"cheap" ~interval
    ~max_consecutive;
  state

let () =
  (* default off: turns never count, never due *)
  let state = Priten_auto.create () in
  check "default off" (not state.Priten_auto.enabled);
  check "default interval 5" (state.Priten_auto.interval = 5);
  for _ = 1 to 10 do
    check "off never due"
      (Priten_auto.record_turn state Priten_auto.Manual
       = Priten_auto.Off)
  done;
  check "off count stays 0" (state.Priten_auto.count = 0);
  (* every 5 completed rounds -> due exactly on the 5th *)
  let state = enabled () in
  for i = 1 to 4 do
    check "counted before interval"
      (Priten_auto.record_turn state Priten_auto.Manual
       = Priten_auto.Counted);
    check "count progresses" (state.Priten_auto.count = i)
  done;
  check "due on 5th"
    (Priten_auto.record_turn state Priten_auto.Manual = Priten_auto.Due);
  check "claim due once" (Priten_auto.claim_due state);
  check "second claim refused" (not (Priten_auto.claim_due state));
  (* accept: labelled, consecutive grows, count resets *)
  check "accept question"
    (Priten_auto.accept state "What about edge cases?");
  check "count reset after accept" (state.Priten_auto.count = 0);
  check "consecutive 1" (state.Priten_auto.consecutive = 1);
  check "labelled wrap"
    (Priten_auto.wrap "What about edge cases?"
     = "[priten 自动追问] What about edge cases?");
  check "auto text detected"
    (Priten_auto.is_auto_text (Priten_auto.wrap "q?"));
  check "manual text not auto"
    (not (Priten_auto.is_auto_text "hello"));
  (* auto answer counts toward the next interval; 4 manual
     rounds after it reach the next due, manual resets
     consecutive *)
  check "auto turn counted"
    (Priten_auto.record_turn state Priten_auto.Auto
     = Priten_auto.Counted);
  check "consecutive kept on auto" (state.Priten_auto.consecutive = 1);
  for _ = 1 to 3 do
    ignore (Priten_auto.record_turn state Priten_auto.Manual)
  done;
  check "manual resets consecutive"
    (state.Priten_auto.consecutive = 0);
  check "due again after 5 total"
    (Priten_auto.record_turn state Priten_auto.Manual = Priten_auto.Due);
  ignore (Priten_auto.claim_due state);
  (* duplicate question (normalized) sends nothing *)
  check "duplicate refused"
    (not (Priten_auto.accept state "  what about EDGE cases？ "));
  check "duplicate resets count" (state.Priten_auto.count = 0);
  check "duplicate note" (contains state.Priten_auto.note "duplicate");
  (* generation failure sends nothing and resets the cycle *)
  let state = enabled ~interval:2 () in
  ignore (Priten_auto.record_turn state Priten_auto.Manual);
  check "due interval 2"
    (Priten_auto.record_turn state Priten_auto.Manual = Priten_auto.Due);
  ignore (Priten_auto.claim_due state);
  Priten_auto.fail state "upstream 500";
  check "failure resets count" (state.Priten_auto.count = 0);
  check "failure note kept" (contains state.Priten_auto.note "upstream 500");
  check "failure frees claim" (not state.Priten_auto.generating);
  (* manual pending / interrupt pauses this round *)
  let state = enabled ~interval:1 () in
  check "due interval 1"
    (Priten_auto.record_turn state Priten_auto.Manual = Priten_auto.Due);
  ignore (Priten_auto.claim_due state);
  Priten_auto.pause state "manual input pending";
  check "pause resets count" (state.Priten_auto.count = 0);
  check "pause note" (contains state.Priten_auto.note "manual input");
  check "pause frees claim" (not state.Priten_auto.generating);
  (* consecutive cap: interval 1 loops are bounded *)
  let state = enabled ~interval:1 ~max_consecutive:2 () in
  let round kind question =
    let decision = Priten_auto.record_turn state kind in
    if decision = Priten_auto.Due then begin
      ignore (Priten_auto.claim_due state);
      ignore (Priten_auto.accept state question)
    end;
    decision
  in
  check "cap round manual due" (round Priten_auto.Manual "q1?" = Priten_auto.Due);
  check "cap auto 1 due" (round Priten_auto.Auto "q2?" = Priten_auto.Due);
  check "cap reached"
    (Priten_auto.record_turn state Priten_auto.Auto = Priten_auto.Capped);
  check "cap resets count" (state.Priten_auto.count = 0);
  check "manual after cap counted/due"
    (round Priten_auto.Manual "q3?" = Priten_auto.Due);
  (* synthetic rounds count but never reset consecutive *)
  let state = enabled ~interval:3 () in
  ignore (Priten_auto.record_turn state Priten_auto.Manual);
  ignore (Priten_auto.claim_due state);
  (* not due yet; claim must refuse *)
  check "claim before due refused" (not state.Priten_auto.generating);
  ignore (Priten_auto.record_turn state Priten_auto.Synthetic);
  check "synthetic due"
    (Priten_auto.record_turn state Priten_auto.Synthetic
     = Priten_auto.Due);
  (* disable clears everything (close/delete/restart: state
     is memory-only, a fresh state is off) *)
  Priten_auto.disable state;
  check "disabled" (not state.Priten_auto.enabled);
  check "disable clears model" (state.Priten_auto.model = None);
  check "disable clears count" (state.Priten_auto.count = 0);
  check "disable clears questions" (state.Priten_auto.questions = []);
  (* validation ranges *)
  check "interval valid" (Priten_auto.valid_interval 1);
  check "interval 0 invalid" (not (Priten_auto.valid_interval 0));
  check "interval huge invalid" (not (Priten_auto.valid_interval 10000));
  check "max valid" (Priten_auto.valid_max_consecutive 3);
  check "max 0 invalid" (not (Priten_auto.valid_max_consecutive 0));
  (* generation prompt + cleaning *)
  let prompt =
    Priten_auto.generation_prompt
      ~context:"user: build it\nassistant: done"
  in
  check "prompt asks one question" (contains prompt "one follow-up");
  check "prompt carries context" (contains prompt "build it");
  check "prompt marker" (contains prompt "priten auto-follow-up");
  check "clean strips label/quotes"
    (Priten_auto.clean_question
       "\n[priten 自动追问] \"What next?\"\nextra line"
     = Some "What next?");
  check "clean empty" (Priten_auto.clean_question "  \n " = None);
  check "clean plain"
    (Priten_auto.clean_question "Why is that?" = Some "Why is that?");
  (* context excerpt caps and keeps the recent tail *)
  let turns =
    List.init 30 (fun i ->
        ("user", Printf.sprintf "turn %d %s" i (String.make 500 'x')))
  in
  let excerpt = Priten_auto.excerpt_of_turns turns in
  check "excerpt capped" (String.length excerpt <= 6000);
  check "excerpt keeps recent" (contains excerpt "turn 29");
  print_endline "test_priten_auto ok"
