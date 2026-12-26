open Ocaml_opencode_lib

(* EINTR in select must not crash (user crash 2026-12-26:
   Unix_error(EINTR, "select") via render_slots).  A signal
   with a handler interrupts the blocking select; the retry
   must keep waiting until data / the real deadline. *)
let () =
  if Sys.os_type = "Win32" then print_endline "test_eintr_select ok (win skip)"
  else begin
    let hits = ref 0 in
    ignore
      (Sys.signal Sys.sigusr1
         (Sys.Signal_handle (fun _ -> incr hits)));
    let r, w = Unix.pipe ~cloexec:true () in
    (* signal ourselves repeatedly while select blocks *)
    let stop = ref false in
    let t =
      Thread.create
        (fun () ->
          while not !stop do
            Unix.kill (Unix.getpid ()) Sys.sigusr1;
            Thread.delay 0.02
          done)
        ()
    in
    let started = Unix.gettimeofday () in
    let readable, _, _ = Platform.Process.select [ r ] [] [] 0.5 in
    let elapsed = Unix.gettimeofday () -. started in
    stop := true;
    Thread.join t;
    assert (readable = []);
    assert (elapsed >= 0.45);
    assert (!hits > 0);
    (* data still wakes it promptly under signal fire *)
    stop := false;
    let t =
      Thread.create
        (fun () ->
          while not !stop do
            Unix.kill (Unix.getpid ()) Sys.sigusr1;
            Thread.delay 0.02
          done)
        ()
    in
    ignore (Unix.write w (Bytes.of_string "x") 0 1);
    let readable, _, _ = Platform.Process.select [ r ] [] [] 5.0 in
    stop := true;
    Thread.join t;
    assert (readable = [ r ]);
    Unix.close r;
    Unix.close w;
    print_endline "test_eintr_select ok"
  end
