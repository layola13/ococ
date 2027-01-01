(* Session background-job registry for wait/cancel coverage of
   shell/image/video jobs (core job/list.ts + tool/plugin/
   {wait,cancel}.ts; codemode/subagent keep their own registries
   and merge in cli). A job settles running -> completed/error/
   cancelled; quiet-cancelled jobs send no background-result
   notice, finished jobs keep theirs until wait claims it inline
   (wait INLINE_CLAIM_KINDS: codemode/shell/image/video). *)

type kind = Shell | Image | Video

let kind_to_string = function
  | Shell -> "shell"
  | Image -> "image"
  | Video -> "video"

type status = Running | Completed | Error_status | Cancelled

let status_to_string = function
  | Running -> "running"
  | Completed -> "completed"
  | Error_status -> "error"
  | Cancelled -> "cancelled"

type job = {
  id : string;
  session_id : string;
  kind : kind;
  command : string option;
  path : string option;
  model : string option;
  (* schema/shell-persistent.ts marker: a shell job started to
     outlive the task. job.list carries it as `persistent: true`
     (ShellPersistent.present); run's background wait skips it
     and quiet-cancels it on exit. *)
  persistent : bool;
  (* Durable background row key (job.notification_id) for jobs
     with a recovery record; the completion notice is admitted
     under this id. Assigned when the job first backgrounds
     (job.ts create/markBackground), never for a foreground job. *)
  mutable notification_id : string option;
  (* job.ts isBackgrounded: a foreground shell registers its job
     at start (block/backgroundAll/cancel/wait see it) but only a
     backgrounded job is listed, claimed by wait, or durable. *)
  mutable backgrounded : bool;
  (* Recovery record JSON (job/recovery.ts) for durable rows;
     [None] jobs never persist. *)
  recovery : Json.t option;
  mutable watching : bool;
  (* job.ts Info.progress: generic live progress (video
     generation reports it); listed in job.list and shown on
     the jobs tab row (util/session.ts jobProgress). *)
  mutable progress : Json.t option;
  mutable status : status;
  mutable body : string;
  mutable quiet_cancelled : bool;
  mutable claimed : bool;
  (* The completion notice reached the owning session (watch
     notify) or a wait claimed the result inline. Until then the
     job is unacknowledged and holds a subagent's report
     (session/background.ts blocking, subagent_join). *)
  mutable acknowledged : bool;
  started_at : float;
  mutable completed_at : float option;
  cancel : unit -> unit;
  poll : unit -> (status * string) option;
  (* ShellResult.notification metadata entries the poll settles
     with (truncated/exit/signal/timeout/killed/outputLength);
     the notice hook merges them after source/shellID/jobID/state. *)
  notice_metadata : (string * Json.t) list ref;
}

let jobs : job list ref = ref []

(* job.ts Event.Updated (experimental.job.updated): fired when a
   listed job starts, moves to background, or ends. The host
   publishes it on the serve SSE bus. *)
let updated_hook : (job -> unit) option ref = ref None

let notify_updated job =
  Option.iter (fun hook -> try hook job with _ -> ()) !updated_hook
let mutex = Mutex.create ()
let counter = ref 0

let with_lock f =
  Mutex.lock mutex;
  Fun.protect ~finally:(fun () -> Mutex.unlock mutex) f

(* Durable-row hooks (job.ts persistBackground/completeBackground),
   installed by Job_recovery.attach: [persist_hook] upserts (or,
   for a claimed/quiet-cancelled job, deletes) the job's recovery
   row; [complete_hook] deletes it once the notice is admitted or
   wait claimed the result inline. *)
let persist_hook : (job -> unit) option ref = ref None
let complete_hook : (job -> unit) option ref = ref None

let persist job =
  if job.backgrounded && job.recovery <> None
     && job.notification_id <> None
  then Option.iter (fun hook -> try hook job with _ -> ()) !persist_hook

let complete job =
  if job.recovery <> None && job.notification_id <> None then
    Option.iter (fun hook -> try hook job with _ -> ()) !complete_hook

let register ~session_id ~kind ?command ?path ?model ?id
    ?notification_id ?(persistent = false) ?(backgrounded = true)
    ?recovery
    ?(cancel = fun () -> ()) ?(poll = fun () -> None)
    ?(notice_metadata = ref []) () =
  with_lock (fun () ->
      let id =
        match id with
        | Some id -> id
        | None ->
            incr counter;
            Printf.sprintf "job_%s_%d" (kind_to_string kind) !counter
      in
      let job =
        {
          id;
          session_id;
          kind;
          command;
          path;
          model;
          persistent;
          notification_id =
            (match notification_id with
             | Some _ as id -> id
             | None ->
                 if backgrounded && recovery <> None then
                   Some ("msg_" ^ Message.Identifier.ascending ())
                 else None);
          backgrounded;
          recovery;
          watching = false;
          progress = None;
          status = Running;
          body = "";
          quiet_cancelled = false;
          claimed = false;
          acknowledged = false;
          started_at = Unix.gettimeofday ();
          completed_at = None;
          cancel;
          poll;
          notice_metadata;
        }
      in
      jobs := job :: List.filter (fun j -> j.id <> id) !jobs;
      job)
  |> fun job ->
  (* Background work is durable before its run starts (job.ts
     create persistBackground). *)
  persist job;
  if job.backgrounded then notify_updated job;
  job

(* Poll and notify outside [mutex]: poll reads/truncates the output
   file and notify publishes on the event bus, either of which can
   block or re-enter this registry (list/find). Holding the lock
   across them deadlocks the watch thread against the TUI footer
   list and freezes the turn with esc interrupt showing. *)
let refresh job =
  if job.status = Running then
    match (try job.poll () with _ -> None) with
    | Some (status, body) ->
        let changed =
          with_lock (fun () ->
              if job.status = Running then begin
                job.status <- status;
                job.body <- body;
                job.completed_at <- Some (Unix.gettimeofday ());
                true
              end
              else false)
        in
        if changed then begin
          persist job;
          if job.backgrounded then notify_updated job
        end
    | None -> ()

let settle job status body =
  let changed =
    with_lock (fun () ->
        if job.status = Running then begin
          job.status <- status;
          job.body <- body;
          job.completed_at <- Some (Unix.gettimeofday ());
          true
        end
        else false)
  in
  if changed then begin
    persist job;
    if job.backgrounded then notify_updated job
  end

(* job.list / runningBackground: backgrounded jobs only. A
   foreground job is reachable by id (find/cancel) but unlisted. *)
let list session_id =
  let mine =
    with_lock (fun () ->
        List.filter (fun j -> j.session_id = session_id) !jobs)
  in
  List.iter refresh mine;
  List.rev
    (List.filter (fun j -> j.backgrounded && not j.quiet_cancelled) mine)

(* The shell list (store/shells.rs session_shells, shell-tab.tsx):
   running shells a session started, foreground included -- exit
   removes a shell, backgrounding is not what lists it. *)
let running_shells session_id =
  let mine =
    with_lock (fun () ->
        List.filter
          (fun j ->
            j.session_id = session_id && j.kind = Shell
            && not j.quiet_cancelled)
          !jobs)
  in
  List.iter refresh mine;
  List.rev (List.filter (fun j -> j.status = Running) mine)

let find session_id id =
  let mine =
    with_lock (fun () ->
        List.filter (fun j -> j.session_id = session_id) !jobs)
  in
  List.iter refresh mine;
  List.find_opt (fun j -> j.id = id) mine

(* Cheap running-shell probe for the TUI animation loop: no
   refresh (the watch thread / foreground waiter settles the
   status), so calling it every tick cannot reap or block. *)
let has_running_shell session_id =
  with_lock (fun () ->
      List.exists
        (fun j ->
          j.session_id = session_id && j.kind = Shell
          && j.status = Running && not j.quiet_cancelled)
        !jobs)

(* ShellDisplay's data.shell.get(id): the shell store is global,
   not session-scoped, so a part rendered in a parent/split view
   still finds its running shell.  Refresh only that job. *)
let find_any id =
  let job =
    with_lock (fun () -> List.find_opt (fun j -> j.id = id) !jobs)
  in
  Option.iter refresh job;
  job

(* Job.cancel quiet (243b76b9): a quiet cancel settles the job
   with no background-result notice and drops it from job.list /
   pending claims; a non-quiet cancel leaves quiet_cancelled
   clear so the watch thread (or a wait claim) delivers the
   cancelled notice. Finished keeps its notice; unknown id is
   missing. [quiet] defaults to true, the historical cancel.ts
   behaviour every in-process caller relied on. *)
type cancel_outcome = Cancelled_now | Already_finished | Missing

let cancel ?(quiet = true) session_id id =
  match find session_id id with
  | None -> Missing
  | Some job ->
      if job.status <> Running then Missing
      else begin
        (try job.cancel () with _ -> ());
        with_lock (fun () ->
            job.status <- Cancelled;
            job.completed_at <- Some (Unix.gettimeofday ());
            job.quiet_cancelled <- quiet);
        persist job;
        if job.backgrounded then notify_updated job;
        (* Reap the killed child: refresh only polls Running jobs,
           so a cancelled shell would otherwise stay a zombie child
           of the host (its group is dead, but the pid lingers).
           Poll until the waitpid inside settles or the grace
           window (SIGTERM, then SIGKILL at 3s) passes. *)
        ignore
          (Thread.create
             (fun () ->
               let rec reap attempts =
                 if attempts > 0 then
                   match (try job.poll () with _ -> None) with
                   | Some _ -> ()
                   | None ->
                       Thread.delay 0.1;
                       reap (attempts - 1)
               in
               reap 100)
             ());
        Cancelled_now
      end

(* wait claim: settled, unclaimed, not quiet-cancelled. *)
let claimable session_id =
  list session_id
  |> List.filter (fun j ->
         j.status <> Running && not j.quiet_cancelled && not j.claimed)

let claim job =
  with_lock (fun () ->
      job.claimed <- true;
      job.acknowledged <- true);
  complete job

(* session/background.ts blocking (subagent_join, graduated in
   2.7): unfinished non-persistent background work owned by the
   session holds its subagent report. A job blocks from
   backgrounding until its completion notice is delivered or a
   wait claims it inline; persistent shells never block, and a
   quiet cancel acknowledges by suppression. *)
let blocking_unacknowledged session_id =
  list session_id
  |> List.filter (fun job ->
         (not job.persistent) && not job.acknowledged)

(* The call read its result inline: no notice, no durable row
   (job.ts consume + completeBackground on deliver=false). *)
let consume job = claim job

(* shell.ts: a settled background shell sends its background-result
   notice without waiting for a wait/list poll. The host installs
   [notify]; the watch thread claims atomically so wait-inline and
   notice never both deliver. *)
let notify_hook : (job -> unit) option ref = ref None

let watch job =
  let start =
    with_lock (fun () ->
        if job.watching then false
        else begin
          job.watching <- true;
          true
        end)
  in
  if start then
    ignore
      (Thread.create
         (fun () ->
           let rec loop () =
             refresh job;
             let settled =
               with_lock (fun () ->
                   if
                     job.status <> Running && job.backgrounded
                     && not job.claimed && not job.quiet_cancelled
                   then begin
                     job.claimed <- true;
                     true
                   end
                   else false)
             in
             if settled then begin
               with_lock (fun () -> job.watching <- false);
               Option.iter
                 (fun notify -> try notify job with _ -> ())
                 !notify_hook;
               with_lock (fun () -> job.acknowledged <- true)
             end
             else if job.status = Running then begin
               Thread.delay 0.2;
               loop ()
             end
             else
               (* Settled in the foreground (or claimed/quiet): the
                  result was read inline. A later background flip
                  re-watches (job.ts background on a finished
                  recoverable job still notifies). *)
               with_lock (fun () -> job.watching <- false)
           in
           loop ())
         ())

(* job.ts background/markBackground: flip a foreground job to
   backgrounded, assigning its notification id and durable row;
   already-backgrounded is a no-op. *)
let background job =
  let flipped =
    with_lock (fun () ->
        if job.backgrounded then false
        else begin
          job.backgrounded <- true;
          if job.recovery <> None && job.notification_id = None then
            job.notification_id <-
              Some ("msg_" ^ Message.Identifier.ascending ());
          true
        end)
  in
  if flipped then begin
    persist job;
    notify_updated job;
    watch job
  end;
  flipped

let background_by_id session_id id =
  match find session_id id with
  | Some job -> background job
  | None -> false

let clear () = with_lock (fun () -> jobs := [])

(* job.ts progress(): record live progress for a running job and
   publish its updated listing when it changed. *)
let set_progress_by_id id progress =
  let changed =
    with_lock (fun () ->
        match List.find_opt (fun j -> j.id = id) !jobs with
        | Some job
          when job.status = Running
               && (match job.progress with
                   | None -> true
                   | Some old ->
                       Json.to_string old <> Json.to_string progress) ->
            job.progress <- Some progress;
            Some job
        | _ -> None)
  in
  Option.iter
    (fun job -> if job.backgrounded then notify_updated job)
    changed

let settle_by_id id status body =
  let changed =
    with_lock (fun () ->
        match List.find_opt (fun j -> j.id = id) !jobs with
        | Some job when job.status = Running ->
            job.status <- status;
            job.body <- body;
            job.completed_at <- Some (Unix.gettimeofday ());
            Some job
        | _ -> None)
  in
  Option.iter
    (fun job ->
      persist job;
      if job.backgrounded then notify_updated job)
    changed

(* Job.runningBackground: every session's running shell/image/video
   jobs, oldest first, refreshed. *)
let all_running () =
  let all = with_lock (fun () -> List.rev !jobs) in
  List.iter refresh all;
  List.filter (fun j -> j.backgrounded && j.status = Running) all

(* jobs.cancelSession: quiet-cancel every running job the session
   owns (session delete / run cleanup send no notice). *)
let cancel_session session_id =
  let mine =
    with_lock (fun () ->
        List.filter (fun j -> j.session_id = session_id) !jobs)
  in
  List.iter
    (fun job ->
      if job.status = Running then
        ignore (cancel ~quiet:true session_id job.id))
    mine

(* jobs.block/backgroundAll: foreground shell and codemode execute
   register as blocking; session.background (ctrl+b) flips every
   blocking entry for the session, the waiter polls and returns its
   background result. *)
type blocking = {
  b_session_id : string;
  b_id : string;
  b_type : string;
  b_title : string;
  b_flag : bool ref;
  b_started : float;
}

let blocking_entries : blocking list ref = ref []

let register_blocking ~session_id ~id ~type_ ~title =
  let flag = ref false in
  with_lock (fun () ->
      blocking_entries :=
        { b_session_id = session_id; b_id = id; b_type = type_;
          b_title = title; b_flag = flag;
          b_started = Unix.gettimeofday () }
        :: List.filter (fun b -> b.b_id <> id) !blocking_entries);
  flag

let unregister_blocking id =
  with_lock (fun () ->
      blocking_entries :=
        List.filter (fun b -> b.b_id <> id) !blocking_entries)

let background_all session_id =
  (* Registered foreground jobs flip first (their durable row and
     notice watcher start here); blocking entries below wake the
     waiters, whose background result then finds the job already
     backgrounded. *)
  let foreground =
    with_lock (fun () ->
        List.filter
          (fun j ->
            j.session_id = session_id && not j.backgrounded
            && j.status = Running)
          !jobs)
  in
  List.iter (fun job -> ignore (background job)) foreground;
  with_lock (fun () ->
      let mine, rest =
        List.partition
          (fun b -> b.b_session_id = session_id && not !(b.b_flag))
          !blocking_entries
      in
      List.iter (fun b -> b.b_flag := true) mine;
      blocking_entries := rest @ mine;
      List.rev mine
      |> List.map (fun b ->
             (b.b_type, if b.b_title = "" then b.b_id else b.b_title)))

let background_synthetic_text backgrounded =
  String.concat "\n"
    ([
       "User requested that active blocking work be moved to the background.";
       "";
       "Backgrounded work:";
     ]
    @ List.map (fun (type_, title) -> "- " ^ type_ ^ ": " ^ title) backgrounded
    @ [
        "";
        "The backgrounded work is still unfinished. Move on to other work if you can. If there is nothing else useful to do, finish your response. Do not wait, sleep, poll, or report the backgrounded work as complete until a later completion notification is added to the conversation.";
      ])

(* job.list surface: quiet-cancelled jobs are gone from the list
   (their notice is suppressed, so nothing may claim them). *)
let all_jobs () =
  let all = with_lock (fun () -> List.rev !jobs) in
  List.iter refresh all;
  List.filter (fun j -> j.backgrounded && not j.quiet_cancelled) all

let cancel_any ?(quiet = true) id =
  let all = with_lock (fun () -> List.rev !jobs) in
  List.iter refresh all;
  match List.find_opt (fun j -> j.id = id) all with
  | None -> Missing
  | Some job -> cancel ~quiet job.session_id id

let blocking_hint session_id =
  with_lock (fun () ->
      List.find_opt
        (fun b ->
          b.b_session_id = session_id && not !(b.b_flag)
          && Unix.gettimeofday () -. b.b_started >= 3.0)
        !blocking_entries
      |> Option.map (fun b -> b.b_id))
