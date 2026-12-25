(* Phase 179: daemon multi-client concurrency.  Phase
   178 serve was a sequential accept loop: one slow or
   idle client blocked every other connection.  This
   fixture pins the concurrent contract over the same
   frame protocol: a client holding a partial frame
   does not block others, concurrent writers lose no
   acked write, a batch is never observed torn by a
   concurrent batch reader, a failing batch never leaks
   its writes, abrupt disconnects (partial frame, close
   before ack) clean up and free the slot, and the
   simultaneous-connection cap queues excess clients
   until a slot frees (max_clients stays the total
   connection count).  Raw sockets with receive
   deadlines so a blocking server fails checks instead
   of hanging the fixture.  Synthetic data only. *)

open Ocaml_opencode_lib

let failures = ref 0
let total = ref 0
let check_mutex = Mutex.create ()

let check name cond =
  Mutex.lock check_mutex;
  incr total;
  if cond then Printf.printf "ok %s\n%!" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n%!" name
  end;
  Mutex.unlock check_mutex

let tmpdir () =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck179-%d" (Unix.getpid ()))
  in
  (try Unix.mkdir base 0o700 with Unix.Unix_error _ -> ());
  base

let wait_socket path =
  let rec go n =
    if Sys.file_exists path then true
    else if n = 0 then false
    else begin
      Unix.sleepf 0.01;
      go (n - 1)
    end
  in
  go 500

let wait_until ?(timeout_s = 10.0) pred =
  let deadline = Unix.gettimeofday () +. timeout_s in
  let rec go () =
    if pred () then true
    else if Unix.gettimeofday () >= deadline then false
    else begin
      Unix.sleepf 0.01;
      go ()
    end
  in
  go ()

(* ---- raw frame client with deadlines ---- *)

let put_u32 buf n =
  Buffer.add_char buf (Char.chr ((n lsr 24) land 0xff));
  Buffer.add_char buf (Char.chr ((n lsr 16) land 0xff));
  Buffer.add_char buf (Char.chr ((n lsr 8) land 0xff));
  Buffer.add_char buf (Char.chr (n land 0xff))

let encode_frame fields =
  let payload = Buffer.create 128 in
  List.iter
    (fun f ->
      put_u32 payload (String.length f);
      Buffer.add_string payload f)
    fields;
  let frame = Buffer.create (Buffer.length payload + 4) in
  put_u32 frame (Buffer.length payload);
  Buffer.add_buffer frame payload;
  Buffer.contents frame

type raw = { fd : Unix.file_descr; mutable next_id : int }

let raw_connect sock =
  let fd = Unix.socket Unix.PF_UNIX Unix.SOCK_STREAM 0 in
  Unix.connect fd (Unix.ADDR_UNIX sock);
  { fd; next_id = 1 }

let raw_send c op args =
  let id = string_of_int c.next_id in
  c.next_id <- c.next_id + 1;
  let bytes = Bytes.of_string (encode_frame (id :: op :: args)) in
  let rec go off =
    if off < Bytes.length bytes then
      go (off + Unix.write c.fd bytes off (Bytes.length bytes - off))
  in
  go 0;
  id

(* [None] on deadline or EOF/error. *)
let raw_recv c timeout_s =
  let deadline = Unix.gettimeofday () +. timeout_s in
  let read_exact buf off len =
    let rec go off len =
      if len = 0 then true
      else
        let remain = deadline -. Unix.gettimeofday () in
        if remain <= 0.0 then false
        else
          match Unix.select [ c.fd ] [] [] remain with
          | [], _, _ -> false
          | _ -> (
              match Unix.read c.fd buf off len with
              | 0 -> false
              | r -> go (off + r) (len - r)
              | exception Unix.Unix_error _ -> false)
    in
    go off len
  in
  let header = Bytes.create 4 in
  if not (read_exact header 0 4) then None
  else
    let len =
      (Char.code (Bytes.get header 0) lsl 24)
      lor (Char.code (Bytes.get header 1) lsl 16)
      lor (Char.code (Bytes.get header 2) lsl 8)
      lor Char.code (Bytes.get header 3)
    in
    if len < 0 || len > 64 * 1024 * 1024 then None
    else
      let payload = Bytes.create len in
      if not (read_exact payload 0 len) then None
      else
        let s = Bytes.to_string payload in
        let u32 i =
          (Char.code s.[i] lsl 24)
          lor (Char.code s.[i + 1] lsl 16)
          lor (Char.code s.[i + 2] lsl 8)
          lor Char.code s.[i + 3]
        in
        let rec fields i acc =
          if i = len then Some (List.rev acc)
          else if i + 4 > len then None
          else
            let flen = u32 i in
            if i + 4 + flen > len then None
            else
              fields (i + 4 + flen)
                (String.sub s (i + 4) flen :: acc)
        in
        fields 0 []

let raw_call c op args =
  let id = raw_send c op args in
  match raw_recv c 5.0 with
  | Some (rid :: "ok" :: payload) when rid = id -> Ok payload
  | Some (rid :: "err" :: kind :: _) when rid = id -> Error kind
  | _ -> Error "timeout-or-malformed"

let hello c = raw_call c "hello" [ "1" ]
let close_op c = ignore (raw_call c "close" [])
let raw_close c = try Unix.close c.fd with Unix.Unix_error _ -> ()

(* ---- server harness ---- *)

let start_server dir name ~max_clients ?max_concurrent () =
  let db = Filename.concat dir (name ^ ".duck") in
  let sock = Filename.concat dir (name ^ ".sock") in
  let result = ref None in
  let _thread =
    Thread.create
      (fun () ->
        result :=
          Some
            (try
               Duck_serve.serve ~db_path:db ~socket_path:sock
                 ~busy_timeout_ms:0 ~max_clients ?max_concurrent ()
             with exn -> Error (Duck_db.classified Duck_db.Other_error
                                  (Printexc.to_string exn))))
      ()
  in
  ignore (wait_socket sock);
  (db, sock, result)

let server_done result =
  wait_until (fun () -> !result <> None)

let scenario name f =
  try
    f ();
    check (name ^ " scenario completed") true
  with _ -> check (name ^ " scenario completed") false

let () =
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  let dir = tmpdir () in
  scenario "s1" (fun () ->
  (* S1: partial-frame holder does not block others *)
  let _db, sock, result = start_server dir "s1" ~max_clients:3 () in
  let a = raw_connect sock in
  check "s1 first hello" (hello a = Ok [ "duck-daemon/1"; "proto=1" ]);
  (* hold a partial frame header *)
  ignore (Unix.write a.fd (Bytes.of_string "\000\000") 0 2);
  let b = raw_connect sock in
  let b_hello_id = raw_send b "hello" [ "1" ] in
  let b_hello = raw_recv b 2.0 in
  check "s1 second hello while first holds partial frame"
    (b_hello = Some [ b_hello_id; "ok"; "duck-daemon/1"; "proto=1" ]);
  check "s1 second ping while first holds partial frame"
    (raw_call b "ping" [] = Ok [ "pong" ]);
  check "s1 second kv write+read while first holds"
    (raw_call b "kv_set" [ "k"; "v"; "1000" ] = Ok []
     && raw_call b "kv_get" [ "k" ] = Ok [ "1"; "v" ]);
  raw_close a;
  close_op b;
  raw_close b;
  let c = raw_connect sock in
  check "s1 third client after partial-frame disconnect"
    (hello c = Ok [ "duck-daemon/1"; "proto=1" ]
     && raw_call c "kv_get" [ "k" ] = Ok [ "1"; "v" ]);
  close_op c;
  raw_close c;
  check "s1 server returns after max_clients"
    (server_done result && !result = Some (Ok ()));
  );
  scenario "s2" (fun () ->
  (* S2: concurrent writers, no lost acked write *)
  let _db, sock, result = start_server dir "s2" ~max_clients:9 () in
  let writers = 8 and per = 25 in
  let writer_errors = Array.make writers 0 in
  let threads =
    List.init writers (fun w ->
        Thread.create
          (fun () ->
            try
              let cl = raw_connect sock in
              if hello cl <> Ok [ "duck-daemon/1"; "proto=1" ] then
                writer_errors.(w) <- writer_errors.(w) + 1;
              for i = 1 to per do
                let key = Printf.sprintf "w%d_%d" w i in
                let value = Printf.sprintf "v%d-%d" w i in
                if raw_call cl "kv_set" [ key; value; "2000" ] <> Ok []
                then writer_errors.(w) <- writer_errors.(w) + 1;
                if raw_call cl "kv_get" [ key ] <> Ok [ "1"; value ]
                then writer_errors.(w) <- writer_errors.(w) + 1
              done;
              close_op cl;
              raw_close cl
            with _ -> writer_errors.(w) <- writer_errors.(w) + 1)
          ())
  in
  List.iter Thread.join threads;
  check "s2 all concurrent writers acked clean"
    (Array.fold_left ( + ) 0 writer_errors = 0);
  let reader = raw_connect sock in
  ignore (hello reader);
  let missing = ref 0 in
  for w = 0 to writers - 1 do
    for i = 1 to per do
      let key = Printf.sprintf "w%d_%d" w i in
      let value = Printf.sprintf "v%d-%d" w i in
      if raw_call reader "kv_get" [ key ] <> Ok [ "1"; value ] then
        incr missing
    done
  done;
  check "s2 every acked write present afterwards" (!missing = 0);
  close_op reader;
  raw_close reader;
  check "s2 server returns after max_clients"
    (server_done result && !result = Some (Ok ()));
  );
  scenario "s3" (fun () ->
  (* S3: batch atomicity under concurrency *)
  let _db, sock, result = start_server dir "s3" ~max_clients:4 () in
  let setup = raw_connect sock in
  ignore (hello setup);
  ignore
    (raw_call setup "batch"
       [ "2"; "kv_set"; "3"; "a"; "0"; "3000"; "kv_set"; "3"; "b";
         "0"; "3000" ]);
  close_op setup;
  raw_close setup;
  let reader_done = ref false in
  let torn = ref 0 in
  let leaked = ref 0 in
  let reader_thread =
    Thread.create
      (fun () ->
        (try
           let cl = raw_connect sock in
           ignore (hello cl);
           for _ = 1 to 60 do
            (match
               raw_call cl "batch"
                 [ "2"; "kv_get"; "1"; "a"; "kv_get"; "1"; "b" ]
             with
             | Ok [ "2"; "2"; "1"; va; "2"; "1"; vb ] ->
                 if va <> vb then incr torn
             | _ -> incr torn);
            if raw_call cl "kv_get" [ "x" ] <> Ok [ "0" ] then
              incr leaked
          done;
          close_op cl;
          raw_close cl
        with _ -> incr torn);
        reader_done := true)
      ()
  in
  let failer_thread =
    Thread.create
      (fun () ->
        try
          let cl = raw_connect sock in
          ignore (hello cl);
          for _ = 1 to 30 do
            ignore
              (raw_call cl "batch"
                 [ "2"; "kv_set"; "3"; "x"; "bad"; "3001";
                   "row_put"; "2"; "missing"; "I1" ])
          done;
          close_op cl;
          raw_close cl
        with _ -> ())
      ()
  in
  let writer = raw_connect sock in
  ignore (hello writer);
  let batch_errors = ref 0 in
  for i = 1 to 50 do
    let v = string_of_int i in
    if
      raw_call writer "batch"
        [ "2"; "kv_set"; "3"; "a"; v; "3002"; "kv_set"; "3"; "b"; v;
          "3002" ]
      <> Ok [ "2"; "0"; "0" ]
    then incr batch_errors
  done;
  check "s3 writer batches acked clean" (!batch_errors = 0);
  (* witness: reader finished while writer still holds
     its connection open *)
  let reader_finished_while_writer_held =
    wait_until ~timeout_s:5.0 (fun () -> !reader_done)
  in
  check "s3 reader ran concurrently with held writer connection"
    reader_finished_while_writer_held;
  close_op writer;
  raw_close writer;
  Thread.join reader_thread;
  Thread.join failer_thread;
  check "s3 batch reader never saw torn pair" (!torn = 0);
  check "s3 failing batch never leaked its write" (!leaked = 0);
  check "s3 server returns after max_clients"
    (server_done result && !result = Some (Ok ()));
  );
  scenario "s4" (fun () ->
  (* S4: abrupt disconnects free the slot *)
  let _db, sock, result = start_server dir "s4" ~max_clients:3 () in
  let a = raw_connect sock in
  ignore (hello a);
  (* send a write then vanish before reading the ack *)
  ignore (raw_send a "kv_set" [ "gone"; "1"; "4000" ]);
  raw_close a;
  let b = raw_connect sock in
  check "s4 client after close-before-ack disconnect"
    (hello b = Ok [ "duck-daemon/1"; "proto=1" ]
     && raw_call b "ping" [] = Ok [ "pong" ]);
  check "s4 write before vanish is acked-or-absent, server alive"
    (match raw_call b "kv_get" [ "gone" ] with
     | Ok [ "0" ] | Ok [ "1"; "1" ] -> true
     | _ -> false);
  raw_close b;
  let c = raw_connect sock in
  check "s4 client after abrupt close without close op"
    (hello c = Ok [ "duck-daemon/1"; "proto=1" ]
     && raw_call c "kv_set" [ "after"; "yes"; "4001" ] = Ok []);
  close_op c;
  raw_close c;
  check "s4 server returns after max_clients"
    (server_done result && !result = Some (Ok ()));
  );
  scenario "s5" (fun () ->
  (* S5: simultaneous cap queues excess until slot frees *)
  let _db, sock, result =
    start_server dir "s5" ~max_clients:3 ~max_concurrent:2 ()
  in
  let a = raw_connect sock in
  let b = raw_connect sock in
  check "s5 two clients at cap hello"
    (hello a = Ok [ "duck-daemon/1"; "proto=1" ]
     && hello b = Ok [ "duck-daemon/1"; "proto=1" ]);
  let c = raw_connect sock in
  let c_hello_id = raw_send c "hello" [ "1" ] in
  check "s5 excess client queued, no hello reply at cap"
    (raw_recv c 0.5 = None);
  close_op a;
  raw_close a;
  check "s5 queued client served after slot frees"
    (raw_recv c 5.0
     = Some [ c_hello_id; "ok"; "duck-daemon/1"; "proto=1" ]);
  check "s5 queued client can write after admission"
    (raw_call c "kv_set" [ "qk"; "qv"; "5000" ] = Ok []
     && raw_call b "kv_get" [ "qk" ] = Ok [ "1"; "qv" ]);
  close_op b;
  raw_close b;
  close_op c;
  raw_close c;
  check "s5 server returns after max_clients"
    (server_done result && !result = Some (Ok ()))
  );
  Printf.printf "phase179 %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
