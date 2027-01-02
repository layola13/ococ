let () =
  let km = Keyed_mutex.make () in
  Keyed_mutex.acquire km "k";
  Printf.printf "size1=%d\n" (Keyed_mutex.size km);
  (* re-acquire by owner: oracle wait sees owner=self *)
  Keyed_mutex.acquire km "k";
  Printf.printf "reacquire=ok size=%d\n" (Keyed_mutex.size km);
  Keyed_mutex.release km "k";
  Printf.printf "after_release size=%d\n" (Keyed_mutex.size km);
  (* stale queue head is self; re-acquire pops it *)
  Keyed_mutex.acquire km "k";
  Printf.printf "reacquire2=ok size=%d\n" (Keyed_mutex.size km);
  Keyed_mutex.release km "k";
  Printf.printf "after_release2 size=%d\n" (Keyed_mutex.size km);
  Keyed_mutex.release km "k";
  Printf.printf "after_release3 size=%d\n" (Keyed_mutex.size km)
