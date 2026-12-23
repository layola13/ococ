(* par624: transcript render-cache day input vs opencode v2.6.6
   (source read as text only, never compiled or run:
   routes/session/index.tsx AssistantFooter + component/usage.tsx
   UsageLimitNotice, util/usage-limits.ts formatReset).

   Gap fixed: formatReset reads the reset instant against the
   local calendar day ("3:00 PM today" vs "Dec 24, 3:00 PM"), so
   a limit notice in an assistant footer is a function of the
   current local date, not only of the message.  The replica's
   per-message render cache keyed its external inputs (catalog
   name, find, subagent cost/model/running, permission-pending,
   retry bypass) but not the local day: a session left open
   across midnight kept yesterday's "Resets ... today" (or kept
   the date form on the reset day itself) until some unrelated
   param changed.  The chunk params of an assistant carrying an
   error now carry the local date, so only those chunks
   re-render when the day rolls over; within a day they still
   cache-hit.  The params-digest cache key is untouched.

   The day rollover is probed by switching TZ between
   Pacific/Kiritimati (UTC+14) and Etc/GMT+12 (UTC-12), whose
   local dates differ at every instant (26h apart), which also
   moves the reset's local clock reading. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par624: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let model : Message.model_ref =
  { providerID = "opencode-go"; id = "mod624"; variant = None }

(* A Go-limit refusal whose body names a reset instant, so the
   footer shows the UsageLimitNotice with its "Resets ..." line
   instead of the plain error. *)
let error : Message.error =
  {
    type_ = "provider.go-limit";
    message = "limit reached";
    status = Some 429;
    retryAfterMs = None;
    response_body =
      Some
        {|{"metadata":{"workspace":"wrk_624","limitName":"5 hour","resetsAt":"2026-12-24T12:00:00.000Z","action":{"kind":"extra_usage","url":"https://opencode.ai/console/wrk_624/go"}}}|};
  }

let messages =
  [
    Message.user ~id:"msg_user_par624" ~time_created:0L "go";
    Message.assistant ~id:"msg_step_par624" ~agent:"build" ~model
      ~time_created:1000L ~time_completed:3000L ~error
      [ Message.Text { text = "partial"; native = None } ];
  ]

let render () =
  Tui_message.render_messages ~color:false ~width:80 messages
  |> String.concat "\n"

let () =
  let saved_tz = Sys.getenv_opt "TZ" in
  let restore () =
    match saved_tz with
    | Some tz -> Unix.putenv "TZ" tz
    | None -> Unix.putenv "TZ" "UTC"
  in
  Fun.protect ~finally:restore (fun () ->
      Unix.putenv "TZ" "Pacific/Kiritimati";
      let first = render () in
      check "limit notice renders" (contains first "Resets ");
      check "limit notice title renders"
        (contains first "OpenCode Go 5-hour limit reached");
      (* within the same local day the error chunk still
         cache-hits: the day input must not defeat the cache *)
      let miss_before = !Tui_message.dbg_miss in
      let again = render () in
      check "same-day render is identical" (again = first);
      check "same-day render cache-hits"
        (!Tui_message.dbg_miss = miss_before);
      (* the local day rolls over (here by TZ, at midnight in
         production): the notice must re-render against the new
         day instead of serving the cached chunk *)
      Unix.putenv "TZ" "Etc/GMT+12";
      let rolled = render () in
      check "notice still renders after day rollover"
        (contains rolled "Resets ");
      check "notice re-renders after day rollover" (rolled <> first);
      (* and back: the first day's rendering is reproduced, not
         the rolled-over one kept *)
      Unix.putenv "TZ" "Pacific/Kiritimati";
      let back = render () in
      check "returning to the first day reproduces its notice"
        (back = first))

(* --- pins: a settled assistant without an error carries no day
   input and keeps cache-hitting across the same TZ switch --- *)
let () =
  let settled =
    [
      Message.user ~id:"msg_user_par624b" ~time_created:0L "go";
      Message.assistant ~id:"msg_step_par624b" ~agent:"build" ~model
        ~time_created:1000L ~time_completed:3000L ~finish:"stop"
        [ Message.Text { text = "done"; native = None } ];
    ]
  in
  let render_settled () =
    Tui_message.render_messages ~color:false ~width:80 settled
    |> String.concat "\n"
  in
  let saved_tz = Sys.getenv_opt "TZ" in
  Fun.protect
    ~finally:(fun () ->
      match saved_tz with
      | Some tz -> Unix.putenv "TZ" tz
      | None -> Unix.putenv "TZ" "UTC")
    (fun () ->
      Unix.putenv "TZ" "Pacific/Kiritimati";
      let first = render_settled () in
      check "settled chunk renders" (contains first "done");
      let miss_before = !Tui_message.dbg_miss in
      Unix.putenv "TZ" "Etc/GMT+12";
      let rolled = render_settled () in
      check "settled chunk unchanged across day rollover"
        (rolled = first);
      check "settled chunk cache-hits across day rollover"
        (!Tui_message.dbg_miss = miss_before))
