(* Swarm server part: registers the single direct tool
   [swarm] (codemode=false, so it sits in the model tool
   surface itself and passes the normal whole-tool
   permission named "swarm"). All semantics live in
   swarm_common.ml; the /swarm TUI panel is a separate
   part sharing the state file. Nothing here rewrites the
   system prompt or tool descriptions of the host session
   (free-model gateway safe), and with the plugin absent
   the tool surface is unchanged. *)
open Plugin_sdk

let string_prop description =
  Json.Object
    [ ("type", Json.String "string"); ("description", Json.String description) ]

let swarm_tool =
  {
    name = "swarm";
    description =
      "Coordinate a pool of worker agents in isolated git worktrees. \
       Actions: pool.add/kill/interrupt/retry/gate/retire/list \
       (retired names auto-increment foo-2; pool full queues \
       pending-pool unless queue:false), board.post/claim/review/list \
       (claims use git \
       refs/claims/<taskId>), schedule (wakeup timer), quota, \
       workflow.agent (spawn one worker), workflow.parallel (wave: \
       spawn N in background, coordinator woken per worker-done; await:true joins capped; non-git dir auto git init, degrades to shared only without git), pool.land / land (auto-commit + merge worker branches), workflow.log, config/config.set (maxWorkers, threads concurrency 0..64, \
       coordinator/worker/reviewer models, cheap/standard/strong \
       tiers). Workers run as real host child sessions (session.spawn, permission inheritance, coordinator wakeup on settle; opencode run subprocess fallback only when the host has no session handler); model \
       allocation rules are explicit and recorded per worker (see \
       config). Use action \"help\" for the full action list. Priority: single-task reads/writes/commands prefer sa_vm_run when present; use swarm only to dispatch multi-task parallel work, and each worker then prefers sa_vm_run inside its worktree.";
    input =
      Some
        (Json.Object
           [
             ("type", Json.String "object");
             ( "properties",
               Json.Object
                 [
                   ( "action",
                     string_prop
                       "pool.add | pool.kill | pool.interrupt | pool.retry | \
                        pool.gate | pool.retire | pool.list | pool.land | land | \
                        | board.post | board.claim | board.review | \
                        board.list | schedule | schedule.list | \
                        schedule.cancel | quota | workflow.agent | \
                        workflow.parallel | workflow.log | config | \
                        config.set | pool.fixed | task.scope | \
                        task.report | ledger | interface.register | \
                        interface.list | audit.run | efficiency | help" );
                   ("name", string_prop "Worker name (pool/workflow)");
                   ( "prompt",
                     string_prop "Task prompt for the worker" );
                   ("task", string_prop "Alias of prompt");
                   ("text", string_prop "Board/schedule text");
                   ( "role",
                     string_prop "coordinator | worker | reviewer" );
                   ( "model",
                     string_prop
                       "Explicit model provider/model for this worker \
                        (wins over tier/role allocation)" );
                   ( "tier",
                     string_prop "Cost tier: cheap | standard | strong" );
                   ( "kind",
                     string_prop
                       "Task kind plan|review|code|test for allocation; \
                        board entry kind for board.post" );
                   ( "quota",
                     string_prop
                       "Known quota state for allocation: ok | unknown \
                        | exhausted (default: last quota query, else \
                        unknown = role default)" );
                   ("agent", string_prop "opencode agent for the worker");
                   ( "repo",
                     string_prop
                       "Git repository for the worktree (default: \
                        session directory)" );
                   ("directory", string_prop "Alias of repo");
                   ( "worktree",
                     Json.Object
                       [
                         ( "description",
                           Json.String
                             "true (default): dedicated git worktree; \
                              false: run in repo dir; string: worktree \
                              path" );
                       ] );
                   ("branch", string_prop "Worktree branch (default swarm/<name>)");
                   ("baseRef", string_prop "Worktree base ref (default HEAD)");
                   ( "background",
                     Json.Object [ ("type", Json.String "boolean") ] );
                   ("await", Json.Object [ ("type", Json.String "boolean") ]);
                   ( "timeoutMs",
                     Json.Object [ ("type", Json.String "integer") ] );
                   ( "killOnTimeout",
                     Json.Object [ ("type", Json.String "boolean") ] );
                   ( "removeWorktree",
                     Json.Object [ ("type", Json.String "boolean") ] );
                   ("channel", string_prop "Board channel (default swarm)");
                   ("from", string_prop "Board author / claimant");
                   ("to", string_prop "Board addressee");
                   ("taskId", string_prop "Board claim/review task id");
                   ( "verdict",
                     string_prop "approve | reject | changes | comment" );
                   ( "atEpochMs",
                     Json.Object [ ("type", Json.String "integer") ] );
                   ( "delayMs",
                     Json.Object [ ("type", Json.String "integer") ] );
                   ("id", string_prop "Schedule id (replaces same id)");
                   ("event", string_prop "Schedule wakeup text");
                   ( "tasks",
                     Json.Object
                       [
                         ("type", Json.String "array");
                         ( "description",
                           Json.String
                             "parallel wave: [{name?,prompt,role?,model?,\
                              tier?,...}]" );
                       ] );
                   ( "prompts",
                     Json.Object [ ("type", Json.String "array") ] );
                   ( "workers",
                     Json.Object [ ("type", Json.String "array") ] );
                   ( "maxWorkers",
                     Json.Object [ ("type", Json.String "integer") ] );
                   ( "threads",
                     Json.Object
                       [
                         ("type", Json.String "integer");
                         ( "description",
                           Json.String
                             "concurrency cap 0..64 (0=unlimited); \
                              excess workers queue" );
                       ] );
                   ( "models",
                     Json.Object
                       [
                         ("type", Json.String "object");
                         ( "description",
                           Json.String
                             "{coordinator,worker,reviewer} model settings" );
                       ] );
                   ( "tiers",
                     Json.Object
                       [
                         ("type", Json.String "object");
                         ( "description",
                           Json.String
                             "{cheap,standard,strong} tier model mapping" );
                       ] );
                   ("providerID", string_prop "Quota provider filter");
                   ( "scope",
                     string_prop
                       "pool.list / pool.land all scope: session (default, only this                         coordinator session's workers) | all (explicit                         global view incl. other/legacy workers)" );
                   ( "limit",
                     Json.Object [ ("type", Json.String "integer") ] );
                   ("names", Json.Object [ ("type", Json.String "array"); ("description", Json.String "pool.land batch worker names") ]);
                   ("all", Json.Object [ ("type", Json.String "boolean"); ("description", Json.String "pool.land all done/retired unlanded workers of this coordinator session (scope all for global)") ]);
                   ("target", string_prop "pool.land target branch (default current; alreadyLanded is per-target)");
                   ("force", Json.Object [ ("type", Json.String "boolean"); ("description", Json.String "land error/killed/idle, or retire-remove dirty worktree") ]);
                   ("push", Json.Object [ ("type", Json.String "boolean") ]);
                   ("ignoreUntracked", Json.Object [ ("type", Json.String "boolean"); ("description", Json.String "land: ignore untracked main-worktree files") ]);
                   ("stash", Json.Object [ ("type", Json.String "boolean"); ("description", Json.String "land: stash main-worktree dirt and pop it back after") ]);
                   ("autoRetire", Json.Object [ ("type", Json.String "boolean"); ("description", Json.String "land: auto-retire + cleanup after verified land (default true)") ]);
                   ("deleteBranch", Json.Object [ ("type", Json.String "boolean") ]);
                   ("precheck", Json.Object [ ("type", Json.String "boolean"); ("description", Json.String "batch land merge-tree conflict precheck (default on for >1)") ]);
                   ("partial", Json.Object [ ("type", Json.String "boolean"); ("description", Json.String "batch land clean workers despite precheck conflicts") ]);
                   ("queue", Json.Object [ ("type", Json.String "boolean"); ("description", Json.String "pool full: queue pending-pool (default) or queue:false to error") ]);
                   ("spawn", Json.Object [ ("type", Json.String "boolean"); ("description", Json.String "false: create idle, do not start the prompt") ]);
                   ("gate", string_prop "pool.gate gate: review | test | acceptance");
                   ("status", string_prop "pool.gate status: passed | failed | changes-requested | pending");
                   ("by", string_prop "pool.gate reviewer identity (same reviewer re-reviews)");
                   ("evidence", string_prop "pool.gate precise evidence for fail/changes (file:line and/or test output)");
                   ("file", string_prop "pool.gate evidence file");
                   ("line", Json.Object [ ("type", Json.String "integer") ]);
                   ("classification", string_prop "test gate fail classification: test-error | product-error");
                   ("reassign", Json.Object [ ("type", Json.String "boolean"); ("description", Json.String "pool.gate: change reviewer") ]);
                   ("planChange", Json.Object [ ("type", Json.String "boolean"); ("description", Json.String "pool.gate: plan changed after loop cap") ]);
                   ("gates", Json.Object [ ("type", Json.String "object"); ("description", Json.String "config.set gates {requireReview,requireTest,requireAcceptance,maxRounds}") ]);
                   ("sinceSeq", Json.Object [ ("type", Json.String "integer"); ("description", Json.String "board.list cursor: only entries with seq > sinceSeq, returns nextSince/hasMore") ]);
                   ("dedupeKey", string_prop "board.post idempotency key");
                   ("recreateWorktree", Json.Object [ ("type", Json.String "boolean"); ("description", Json.String "pool.retry: re-add a removed worktree from its branch") ]);
                   ("meta", Json.Object [ ("description", Json.String "Board metadata") ]);
                   ("module", string_prop "Fixed-pool module affinity: dispatch without name reuses that module worker/session/worktree");
                   ("modules", Json.Object [ ("type", Json.String "array"); ("description", Json.String "pool.fixed module names (default fixed-1..N, size default 3)") ]);
                   ("size", Json.Object [ ("type", Json.String "integer"); ("description", Json.String "fixed pool size") ]);
                   ("files", Json.Object [ ("type", Json.String "array"); ("description", Json.String "explicit per-round scoped files (repo-relative, taskFileLimit default 8)") ]);
                   ("items", Json.Object [ ("type", Json.String "array"); ("description", Json.String "task.report [{file,status:done|partial|not-started}] covering every scoped file") ]);
                   ("commit", Json.Object [ ("type", Json.String "boolean"); ("description", Json.String "task.report: incremental scoped commit now") ]);
                   ("entries", Json.Object [ ("type", Json.String "array"); ("description", Json.String "ledger [{upstream,upstreamFunction?,target,status,worker,sha?,missingDeps?}]") ]);
                   ("definition", string_prop "interface.register contract definition (conflicting redefinition refused)");
                   ("fixedPoolSize", Json.Object [ ("type", Json.String "integer") ]);
                   ("taskFileLimit", Json.Object [ ("type", Json.String "integer"); ("description", Json.String "per-round file cap, 0=unlimited") ]);
                   ("requireAudit", Json.Object [ ("type", Json.String "boolean"); ("description", Json.String "land requires coordinator audit pass for scoped/fixed workers") ]);
                 ] );
             ("required", Json.Array [ Json.String "action" ]);
             ("additionalProperties", Json.Bool true);
           ]);
    codemode = Some false;
    permission = None;
    run =
      (fun ~input ~context -> Swarm_common.handle ~input ~context);
  }

let () =
  serve_server
    {
      (default_server ~id:"swarm") with
      tools = [ swarm_tool ];
      on_event = Swarm_common.on_host_event;
      needs_state = false;
      on_load =
        (fun _ ->
          (* wakeup scheduler + worker reaper: fires due
             schedules and worker-done/error board entries
             without polling from the coordinator *)
          Swarm_common.start_scheduler ();
          Ok ());
    }
