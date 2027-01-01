open Ocaml_opencode_lib

(* opencode 2.7 cherry-pick section 8: SSE events up to 64 MiB and
   decoded session history cached across steps. *)

let mib = 1024 * 1024
let max_event = 64 * mib

let feed_chunks parser chunk_size text =
  let out = ref [] in
  let pos = ref 0 in
  while !pos < String.length text do
    let take = min chunk_size (String.length text - !pos) in
    out := !out @ Stream.feed parser (String.sub text !pos take);
    pos := !pos + take
  done;
  !out

let () =
  (* --- SSE: a payload of exactly 64 MiB is not truncated --- *)
  let payload = String.make max_event 'x' in
  let parser = Stream.create ~terminal:Stream.never_terminal () in
  let got =
    feed_chunks parser mib ("data: " ^ payload ^ "\n\n")
    @ Stream.finish parser
  in
  assert (List.length got = 1);
  assert (String.length (List.hd got) = max_event);
  assert (List.hd got = payload);
  (* Multi-line data: joined payload (with the joining newline)
     of exactly 64 MiB also passes. *)
  let half = String.make (max_event / 2) 'y' in
  let parser = Stream.create ~terminal:Stream.never_terminal () in
  let got =
    feed_chunks parser mib
      ("data: " ^ half ^ "\ndata: "
       ^ String.make (max_event / 2 - 1) 'z'
       ^ "\n\n")
  in
  assert (List.length got = 1);
  assert (String.length (List.hd got) = max_event);
  (* One byte over: Framing_error, never a truncated payload. *)
  let parser = Stream.create ~terminal:Stream.never_terminal () in
  let over =
    try
      ignore
        (feed_chunks parser mib
           ("data: " ^ String.make (max_event + 1) 'x' ^ "\n\n"));
      false
    with Stream.Framing_error _ -> true
  in
  assert over;
  Printf.printf "sse 64MiB ok\n%!"

let get_ok = function
  | Ok value -> value
  | Error error -> failwith (Sqlite_store.error_to_string error)

let location =
  {
    Sqlite_store.project_id = "proj_cherry27_8";
    directory = "/tmp/project";
    slug = "test-slug";
    version = "2.6.6";
    workspace_id = None;
    path = None;
  }

let () =
  let store = get_ok (Sqlite_store.open_store ":memory:") in
  get_ok
    (Sqlite_store.upsert_project store ~id:"proj_cherry27_8"
       ~worktree:"/tmp/project" ());
  let session =
    get_ok (Sqlite_store.create_session store ~title:"long" ~location ())
  in
  let session_id = Session.id session in
  (* Long session: 600 messages with ~2 KiB of text each. *)
  let body = String.make 2048 'a' in
  for i = 1 to 600 do
    ignore
      (Session.add_message session
         (Message.user (Printf.sprintf "msg-%d %s" i body)))
  done;
  ignore (get_ok (Sqlite_store.save_session store ~location session));
  let load () =
    get_ok
      (Sqlite_store.messages store session_id ~order:Session_store.Asc ())
  in
  let first = load () in
  assert (List.length first = 600);
  (* Repeated history loads (across steps) hit the decode cache:
     same physical messages, and much faster than the cold load. *)
  let time_loads n =
    let start = Unix.gettimeofday () in
    let last = ref [] in
    for _ = 1 to n do
      last := load ()
    done;
    (Unix.gettimeofday () -. start, !last)
  in
  let cold_start = Unix.gettimeofday () in
  ignore (load ());
  let cold = Unix.gettimeofday () -. cold_start in
  let warm_total, warm = time_loads 10 in
  Printf.printf
    "history load: one load %.1fms, 10 warm loads %.1fms (%.1fms each)\n%!"
    (cold *. 1000.) (warm_total *. 1000.) (warm_total *. 100.);
  assert (List.length warm = 600);
  assert (List.hd warm == List.hd first);
  assert (List.nth warm 599 == List.nth first 599);
  (* Invalidation: a new message appended after caching is read,
     not served stale from the cache. *)
  let extra = Message.user "brand new message" in
  ignore (get_ok (Sqlite_store.append_message store session_id extra));
  let after = load () in
  assert (List.length after = 601);
  assert (Message.id (List.nth after 600) = Message.id extra);
  assert (Message.text_of (List.nth after 600) = "brand new message");
  (* An updated message (same id, new text) is not read stale. *)
  let updated =
    Message.user ~id:(Message.id extra) "edited text, different length"
  in
  assert (get_ok (Sqlite_store.update_message store session_id updated));
  let after_edit = load () in
  assert (List.length after_edit = 601);
  assert (
    Message.text_of (List.nth after_edit 600)
    = "edited text, different length");
  (* Same-length edit through this store: aggregates cannot tell
     it apart, explicit invalidation must. *)
  let same_length =
    Message.user ~id:(Message.id extra) "edited text, different lengtX"
  in
  assert (get_ok (Sqlite_store.update_message store session_id same_length));
  let after_same = load () in
  assert (
    Message.text_of (List.nth after_same 600)
    = "edited text, different lengtX");
  (* Cache stays bounded. *)
  let hits, misses, entries, bytes = Sqlite_store.decoded_cache_stats store in
  Printf.printf "decode cache: hits=%d misses=%d entries=%d bytes=%d\n%!"
    hits misses entries bytes;
  assert (hits > 0);
  assert (misses >= 600);
  assert (bytes <= 32 * mib);
  assert (entries <= 8192);
  let h_hits, h_misses, h_entries, h_bytes =
    Sqlite_store.history_cache_stats store
  in
  Printf.printf "history cache: hits=%d misses=%d entries=%d bytes=%d\n%!"
    h_hits h_misses h_entries h_bytes;
  assert (h_hits >= 10);
  assert (h_misses >= 1);
  assert (h_entries <= 16);
  assert (h_bytes <= 64 * mib);
  Sqlite_store.close store;
  Printf.printf "history decode cache ok\n%!"
