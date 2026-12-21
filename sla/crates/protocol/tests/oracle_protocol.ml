(* Differential oracle for protocol: runs the real lib/protocol.ml
   and prints one line per case; the SLA harness mirrors it. *)
open Protocol

let show_params params =
  String.concat ";" (List.map (fun (k, v) -> k ^ "=" ^ v) params)

let show_route i r =
  Printf.printf "r:%d:%s|%s|%s|%s|%s\n" i r.group r.method_ r.operation r.path
    (if r.experimental then "exp" else "std")

(* ---- P1 coverage expansion sections ---- *)
let p1_toggle_op op =
  let prefix = "experimental." in
  if String.length op >= 13 && String.sub op 0 13 = prefix then
    String.sub op 13 (String.length op - 13)
  else prefix ^ op

let p1_concrete path =
  split_path path
  |> List.map (fun seg ->
         if seg = "*" then "w1/w2"
         else if String.length seg > 0 && seg.[0] = ':' then
           "p_" ^ String.sub seg 1 (String.length seg - 1)
         else seg)
  |> String.concat "/"
  |> fun s -> "/" ^ s

let p1_show_found = function
  | Some r ->
      Printf.sprintf "%s|%s|%s|%s" r.group r.method_ r.path
        (if r.experimental then "exp" else "std")
  | None -> "none"

let p1_distinct xs =
  List.fold_left (fun acc x -> if List.mem x acc then acc else acc @ [ x ]) [] xs

let p1_rc () =
  let r = route "g" "GET" "op" "/api/experimental" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 0 "op" "/api/experimental" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "op" "/api/experimental/" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 1 "op" "/api/experimental/" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "op" "/api/experimental/x" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 2 "op" "/api/experimental/x" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "experimental.op" "/api/experimental/x" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 3 "experimental.op" "/api/experimental/x" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "experimental." "/api/experimental/x" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 4 "experimental." "/api/experimental/x" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "experimental" "/api/experimental/x" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 5 "experimental" "/api/experimental/x" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "experimentalx.op" "/api/experimental/x" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 6 "experimentalx.op" "/api/experimental/x" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "Experimental.op" "/api/experimental/x" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 7 "Experimental.op" "/api/experimental/x" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "" "/api/experimental/x" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 8 "" "/api/experimental/x" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" ".op" "/api/experimental/x" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 9 ".op" "/api/experimental/x" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "experimental..op" "/api/experimental/x" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 10 "experimental..op" "/api/experimental/x" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "experimental.experimental.op" "/api/experimental/x" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 11 "experimental.experimental.op" "/api/experimental/x" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "op" "/api/experimentalX" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 12 "op" "/api/experimentalX" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "op" "/api/experimentalX/y" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 13 "op" "/api/experimentalX/y" r.operation (if r.experimental then "exp" else "std");
  ()

let p1_rc1 () =
  let r = route "g" "GET" "op" "/api/experimenta" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 14 "op" "/api/experimenta" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "op" "/api/experimentalll/" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 15 "op" "/api/experimentalll/" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "op" "api/experimental/x" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 16 "op" "api/experimental/x" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "op" "/API/experimental/x" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 17 "op" "/API/experimental/x" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "op" "/api/Experimental/x" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 18 "op" "/api/Experimental/x" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "op" "/api/experimental//x" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 19 "op" "/api/experimental//x" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "op" "//api/experimental/x" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 20 "op" "//api/experimental/x" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "op" "/api/experimental?x" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 21 "op" "/api/experimental?x" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "op" "/api/experimental#x" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 22 "op" "/api/experimental#x" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "op" "" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 23 "op" "" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "op" "/" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 24 "op" "/" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "op" "/api" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 25 "op" "/api" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "experimental.op" "/api/agent" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 26 "experimental.op" "/api/agent" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "op" "/api/agent" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 27 "op" "/api/agent" r.operation (if r.experimental then "exp" else "std");
  ()

let p1_rc2 () =
  let r = route "g" "GET" "" "/api/agent" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 28 "" "/api/agent" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "experimental." "/api/agent" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 29 "experimental." "/api/agent" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "op" "/api/experimental." in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 30 "op" "/api/experimental." r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "op" "/api/experimental-foo" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 31 "op" "/api/experimental-foo" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "op" "/api/experimental_foo" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 32 "op" "/api/experimental_foo" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "experimental.op" "/api/experimental" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 33 "experimental.op" "/api/experimental" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "xxxxxxxxxxxxx" "/api/experimental/x" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 34 "xxxxxxxxxxxxx" "/api/experimental/x" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "experimental.xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx" "/api/experimental/x" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 35 "experimental.xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx" "/api/experimental/x" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "op" "/api/experimental/yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 36 "op" "/api/experimental/yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "op " "/api/experimental/x" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 37 "op " "/api/experimental/x" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" " op" "/api/experimental/x" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 38 " op" "/api/experimental/x" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "experimental.op " "/api/experimental/x" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 39 "experimental.op " "/api/experimental/x" r.operation (if r.experimental then "exp" else "std");
  let r = route "g" "GET" "EXPERIMENTAL.op" "/api/experimental/x" in
  Printf.printf "rc:%d:%s|%s=%s|%s\n" 40 "EXPERIMENTAL.op" "/api/experimental/x" r.operation (if r.experimental then "exp" else "std");
  ()


let p1_find_all () =
  List.iteri
    (fun i r ->
      Printf.printf "fa:%d:%s=%s\n" i r.operation
        (p1_show_found (find_operation r.operation));
      if r.experimental then begin
        let t = p1_toggle_op r.operation in
        Printf.printf "ft:%d:%s=%s\n" i t (p1_show_found (find_operation t))
      end)
    routes

let p1_groups_all () =
  List.iter
    (fun g ->
      let rs = routes_in_group g in
      Printf.printf "ga:%s=%d:%s\n" g (List.length rs)
        (String.concat "," (List.map (fun r -> r.operation) rs)))
    (p1_distinct (List.map (fun r -> r.group) routes))
let p1_gn0 () =
  let rs = routes_in_group "server" in
  Printf.printf "gn:%s=%d:%s\n" "server" (List.length rs) (String.concat "," (List.map (fun r -> r.operation) rs));
  let rs = routes_in_group "server." in
  Printf.printf "gn:%s=%d:%s\n" "server." (List.length rs) (String.concat "," (List.map (fun r -> r.operation) rs));
  let rs = routes_in_group "Server.agent" in
  Printf.printf "gn:%s=%d:%s\n" "Server.agent" (List.length rs) (String.concat "," (List.map (fun r -> r.operation) rs));
  let rs = routes_in_group "server.agent " in
  Printf.printf "gn:%s=%d:%s\n" "server.agent " (List.length rs) (String.concat "," (List.map (fun r -> r.operation) rs));
  let rs = routes_in_group " server.agent" in
  Printf.printf "gn:%s=%d:%s\n" " server.agent" (List.length rs) (String.concat "," (List.map (fun r -> r.operation) rs));
  let rs = routes_in_group "server..agent" in
  Printf.printf "gn:%s=%d:%s\n" "server..agent" (List.length rs) (String.concat "," (List.map (fun r -> r.operation) rs));
  let rs = routes_in_group "agent" in
  Printf.printf "gn:%s=%d:%s\n" "agent" (List.length rs) (String.concat "," (List.map (fun r -> r.operation) rs));
  let rs = routes_in_group "server.experimental." in
  Printf.printf "gn:%s=%d:%s\n" "server.experimental." (List.length rs) (String.concat "," (List.map (fun r -> r.operation) rs));
  let rs = routes_in_group "server.sessionx" in
  Printf.printf "gn:%s=%d:%s\n" "server.sessionx" (List.length rs) (String.concat "," (List.map (fun r -> r.operation) rs));
  ()

let p1_gn1 () =
  let rs = routes_in_group "server.sessio" in
  Printf.printf "gn:%s=%d:%s\n" "server.sessio" (List.length rs) (String.concat "," (List.map (fun r -> r.operation) rs));
  let rs = routes_in_group "server.fs " in
  Printf.printf "gn:%s=%d:%s\n" "server.fs " (List.length rs) (String.concat "," (List.map (fun r -> r.operation) rs));
  let rs = routes_in_group "SERVER.FS" in
  Printf.printf "gn:%s=%d:%s\n" "SERVER.FS" (List.length rs) (String.concat "," (List.map (fun r -> r.operation) rs));
  let rs = routes_in_group "server.mcp" in
  Printf.printf "gn:%s=%d:%s\n" "server.mcp" (List.length rs) (String.concat "," (List.map (fun r -> r.operation) rs));
  let rs = routes_in_group "server.rpc" in
  Printf.printf "gn:%s=%d:%s\n" "server.rpc" (List.length rs) (String.concat "," (List.map (fun r -> r.operation) rs));
  let rs = routes_in_group "server.server" in
  Printf.printf "gn:%s=%d:%s\n" "server.server" (List.length rs) (String.concat "," (List.map (fun r -> r.operation) rs));
  let rs = routes_in_group "server.worktree" in
  Printf.printf "gn:%s=%d:%s\n" "server.worktree" (List.length rs) (String.concat "," (List.map (fun r -> r.operation) rs));
  ()


let p1_census () =
  List.iter
    (fun m ->
      Printf.printf "mc:%s=%d\n" m
        (List.length (List.filter (fun r -> r.method_ = m) routes)))
    (p1_distinct (List.map (fun r -> r.method_) routes));
  let dup key =
    let rec go seen n = function
      | [] -> n
      | r :: rest ->
          let k = key r in
          go (k :: seen) (if List.mem k seen then n + 1 else n) rest
    in
    go [] 0 routes
  in
  let has_param r =
    List.exists (fun s -> String.length s > 0 && s.[0] = ':') (split_path r.path)
  in
  let has_wild r =
    match List.rev (split_path r.path) with "*" :: _ -> true | _ -> false
  in
  Printf.printf
    "census:exp=%d:std=%d:params=%d:wild=%d:dupop=%d:dupmp=%d:duppath=%d:maxpath=%d:maxop=%d:maxgroup=%d\n"
    (List.length (List.filter (fun r -> r.experimental) routes))
    (List.length (List.filter (fun r -> not r.experimental) routes))
    (List.length (List.filter has_param routes))
    (List.length (List.filter has_wild routes))
    (dup (fun r -> r.operation))
    (dup (fun r -> r.method_ ^ " " ^ r.path))
    (dup (fun r -> r.path))
    (List.fold_left (fun a r -> max a (String.length r.path)) 0 routes)
    (List.fold_left (fun a r -> max a (String.length r.operation)) 0 routes)
    (List.fold_left (fun a r -> max a (String.length r.group)) 0 routes)
let p1_sp0 () =
  let parts = split_path "a/b/c" in
  Printf.printf "sp:%s=[%s]:%d\n" "a/b/c" (String.concat ";" parts) (List.length parts);
  let parts = split_path "/a/b/c/" in
  Printf.printf "sp:%s=[%s]:%d\n" "/a/b/c/" (String.concat ";" parts) (List.length parts);
  let parts = split_path "//a///b//" in
  Printf.printf "sp:%s=[%s]:%d\n" "//a///b//" (String.concat ";" parts) (List.length parts);
  let parts = split_path "." in
  Printf.printf "sp:%s=[%s]:%d\n" "." (String.concat ";" parts) (List.length parts);
  let parts = split_path ".." in
  Printf.printf "sp:%s=[%s]:%d\n" ".." (String.concat ";" parts) (List.length parts);
  let parts = split_path "./a" in
  Printf.printf "sp:%s=[%s]:%d\n" "./a" (String.concat ";" parts) (List.length parts);
  let parts = split_path "a/." in
  Printf.printf "sp:%s=[%s]:%d\n" "a/." (String.concat ";" parts) (List.length parts);
  let parts = split_path "a/.." in
  Printf.printf "sp:%s=[%s]:%d\n" "a/.." (String.concat ";" parts) (List.length parts);
  let parts = split_path "a/./b/../c" in
  Printf.printf "sp:%s=[%s]:%d\n" "a/./b/../c" (String.concat ";" parts) (List.length parts);
  let parts = split_path "*" in
  Printf.printf "sp:%s=[%s]:%d\n" "*" (String.concat ";" parts) (List.length parts);
  ()

let p1_sp1 () =
  let parts = split_path "/*/*" in
  Printf.printf "sp:%s=[%s]:%d\n" "/*/*" (String.concat ";" parts) (List.length parts);
  let parts = split_path ":x/:y" in
  Printf.printf "sp:%s=[%s]:%d\n" ":x/:y" (String.concat ";" parts) (List.length parts);
  let parts = split_path "a:b" in
  Printf.printf "sp:%s=[%s]:%d\n" "a:b" (String.concat ";" parts) (List.length parts);
  let parts = split_path "a?b/c" in
  Printf.printf "sp:%s=[%s]:%d\n" "a?b/c" (String.concat ";" parts) (List.length parts);
  let parts = split_path "a#b" in
  Printf.printf "sp:%s=[%s]:%d\n" "a#b" (String.concat ";" parts) (List.length parts);
  let parts = split_path "a%2Fb" in
  Printf.printf "sp:%s=[%s]:%d\n" "a%2Fb" (String.concat ";" parts) (List.length parts);
  let parts = split_path "a%20b" in
  Printf.printf "sp:%s=[%s]:%d\n" "a%20b" (String.concat ";" parts) (List.length parts);
  let parts = split_path "a b/c d" in
  Printf.printf "sp:%s=[%s]:%d\n" "a b/c d" (String.concat ";" parts) (List.length parts);
  let parts = split_path "-/_/.hidden" in
  Printf.printf "sp:%s=[%s]:%d\n" "-/_/.hidden" (String.concat ";" parts) (List.length parts);
  let parts = split_path "a\\b/c" in
  Printf.printf "sp:%s=[%s]:%d\n" "a\\b/c" (String.concat ";" parts) (List.length parts);
  ()

let p1_sp2 () =
  let parts = split_path "0/1/2" in
  Printf.printf "sp:%s=[%s]:%d\n" "0/1/2" (String.concat ";" parts) (List.length parts);
  let parts = split_path "a//" in
  Printf.printf "sp:%s=[%s]:%d\n" "a//" (String.concat ";" parts) (List.length parts);
  let parts = split_path "//a" in
  Printf.printf "sp:%s=[%s]:%d\n" "//a" (String.concat ";" parts) (List.length parts);
  let parts = split_path "a/b//c///d" in
  Printf.printf "sp:%s=[%s]:%d\n" "a/b//c///d" (String.concat ";" parts) (List.length parts);
  let parts = split_path "...." in
  Printf.printf "sp:%s=[%s]:%d\n" "...." (String.concat ";" parts) (List.length parts);
  let parts = split_path "a...b" in
  Printf.printf "sp:%s=[%s]:%d\n" "a...b" (String.concat ";" parts) (List.length parts);
  let parts = split_path "~user/x" in
  Printf.printf "sp:%s=[%s]:%d\n" "~user/x" (String.concat ";" parts) (List.length parts);
  let parts = split_path "a+b/c=d&e" in
  Printf.printf "sp:%s=[%s]:%d\n" "a+b/c=d&e" (String.concat ";" parts) (List.length parts);
  ()

let p1_tm0 () =
  (match match_template "/a/:x" "/a/b/c" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/:x" "/a/b/c" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/:x" "/a/b/c");
  (match match_template "/a/:x/c" "/a/b/c" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/:x/c" "/a/b/c" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/:x/c" "/a/b/c");
  (match match_template "/a/:x/c" "/a/b/d" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/:x/c" "/a/b/d" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/:x/c" "/a/b/d");
  (match match_template "/:x/:x" "/1/2" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/:x/:x" "/1/2" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/:x/:x" "/1/2");
  (match match_template "/:x/:y/:x" "/1/2/3" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/:x/:y/:x" "/1/2/3" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/:x/:y/:x" "/1/2/3");
  (match match_template "/a/*" "/a" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/*" "/a" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/*" "/a");
  (match match_template "/a/*" "/a/" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/*" "/a/" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/*" "/a/");
  (match match_template "/a/*" "/a/b" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/*" "/a/b" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/*" "/a/b");
  (match match_template "/a/*" "/a/b/c/d" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/*" "/a/b/c/d" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/*" "/a/b/c/d");
  (match match_template "/*" "/a" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/*" "/a" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/*" "/a");
  (match match_template "*" "a/b/c" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "*" "a/b/c" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "*" "a/b/c");
  (match match_template "*" "" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "*" "" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "*" "");
  ()

let p1_tm1 () =
  (match match_template "/**" "/x" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/**" "/x" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/**" "/x");
  (match match_template "/**" "/**" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/**" "/**" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/**" "/**");
  (match match_template "/*x" "/ax" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/*x" "/ax" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/*x" "/ax");
  (match match_template "/*x" "/*x" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/*x" "/*x" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/*x" "/*x");
  (match match_template "/x*" "/x*" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/x*" "/x*" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/x*" "/x*");
  (match match_template "/x*" "/xy" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/x*" "/xy" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/x*" "/xy");
  (match match_template "/:" "/v" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/:" "/v" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/:" "/v");
  (match match_template "/::x" "/v" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/::x" "/v" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/::x" "/v");
  (match match_template "/:x:y" "/v" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/:x:y" "/v" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/:x:y" "/v");
  (match match_template "/:x-y_z.1" "/v" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/:x-y_z.1" "/v" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/:x-y_z.1" "/v");
  (match match_template "/a/:x/*" "/a/b" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/:x/*" "/a/b" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/:x/*" "/a/b");
  (match match_template "/a/:x/*" "/a/b/c/d" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/:x/*" "/a/b/c/d" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/:x/*" "/a/b/c/d");
  ()

let p1_tm2 () =
  (match match_template "/a/*/:x" "/a/b/c" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/*/:x" "/a/b/c" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/*/:x" "/a/b/c");
  (match match_template "/a/*/c" "/a/b/c" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/*/c" "/a/b/c" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/*/c" "/a/b/c");
  (match match_template "/a/*/c" "/a/*/c" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/*/c" "/a/*/c" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/*/c" "/a/*/c");
  (match match_template "/a//b" "/a/b" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a//b" "/a/b" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a//b" "/a/b");
  (match match_template "/a/b" "/a//b" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/b" "/a//b" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/b" "/a//b");
  (match match_template "/a/b/" "/a/b" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/b/" "/a/b" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/b/" "/a/b");
  (match match_template "a/b" "/a/b" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "a/b" "/a/b" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "a/b" "/a/b");
  (match match_template "/a/b" "a/b" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/b" "a/b" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/b" "a/b");
  (match match_template "/a/%20" "/a/%20" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/%20" "/a/%20" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/%20" "/a/%20");
  (match match_template "/a/%20" "/a/ " with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/%20" "/a/ " (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/%20" "/a/ ");
  (match match_template "/a/b c" "/a/b c" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/b c" "/a/b c" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/b c" "/a/b c");
  (match match_template "/a/." "/a/." with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/." "/a/." (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/." "/a/.");
  ()

let p1_tm3 () =
  (match match_template "/a/.." "/a/.." with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/.." "/a/.." (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/.." "/a/..");
  (match match_template "/a/:x" "/a/." with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/:x" "/a/." (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/:x" "/a/.");
  (match match_template "/a/:x" "/a/.." with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/:x" "/a/.." (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/:x" "/a/..");
  (match match_template "/a/:x" "/a/*" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/:x" "/a/*" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/:x" "/a/*");
  (match match_template "/a/:x" "/a/:y" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/:x" "/a/:y" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/:x" "/a/:y");
  (match match_template "/API" "/api" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/API" "/api" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/API" "/api");
  (match match_template "/api" "/API" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/api" "/API" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/api" "/API");
  (match match_template "/a/:X" "/a/v" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/:X" "/a/v" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/:X" "/a/v");
  (match match_template "/a/b?x" "/a/b?x" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/b?x" "/a/b?x" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/b?x" "/a/b?x");
  (match match_template "/a/b" "/a/b?x=1" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/b" "/a/b?x=1" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/b" "/a/b?x=1");
  (match match_template "/a/:x" "/a/b?x=1" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/:x" "/a/b?x=1" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/:x" "/a/b?x=1");
  (match match_template "/a/*" "/a/b?x/c" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/*" "/a/b?x/c" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/*" "/a/b?x/c");
  ()

let p1_tm4 () =
  (match match_template "/" "/" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/" "/" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/" "/");
  (match match_template "/" "" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/" "" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/" "");
  (match match_template "" "/" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "" "/" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "" "/");
  (match match_template "/a" "/a/" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a" "/a/" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a" "/a/");
  (match match_template "/:a/:b/:c/:d/:e" "/1/2/3/4/5" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/:a/:b/:c/:d/:e" "/1/2/3/4/5" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/:a/:b/:c/:d/:e" "/1/2/3/4/5");
  (match match_template "/:a/:b" "/1" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/:a/:b" "/1" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/:a/:b" "/1");
  (match match_template "/x/:id/y/:id" "/x/1/y/2" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/x/:id/y/:id" "/x/1/y/2" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/x/:id/y/:id" "/x/1/y/2");
  (match match_template "/a/:x" "//a//v//" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/:x" "//a//v//" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/:x" "//a//v//");
  (match match_template "///:x///" "/v" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "///:x///" "/v" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "///:x///" "/v");
  (match match_template "/a/*" "/b/c" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/*" "/b/c" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/*" "/b/c");
  (match match_template "/:x/*" "/only" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/:x/*" "/only" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/:x/*" "/only");
  (match match_template "/:x/*" "/a/b/c" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/:x/*" "/a/b/c" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/:x/*" "/a/b/c");
  ()

let p1_tm5 () =
  (match match_template "/a/b/c/d/e/f" "/a/b/c/d/e/f" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/b/c/d/e/f" "/a/b/c/d/e/f" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/b/c/d/e/f" "/a/b/c/d/e/f");
  (match match_template "/a/b/c/d/e/f" "/a/b/c/d/e/g" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/b/c/d/e/f" "/a/b/c/d/e/g" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/b/c/d/e/f" "/a/b/c/d/e/g");
  (match match_template "/a/:x" "/a/zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/:x" "/a/zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/:x" "/a/zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz");
  (match match_template "/qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq" "/qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq" "/qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq" "/qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq");
  (match match_template "/a/:x" "/a/b;c=d" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/:x" "/a/b;c=d" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/:x" "/a/b;c=d");
  (match match_template "/a/:x" "/a/b+c" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/:x" "/a/b+c" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/:x" "/a/b+c");
  (match match_template "/a/:x" "/a/b~c" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/:x" "/a/b~c" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/:x" "/a/b~c");
  (match match_template "/a/:x" "/a/b@c" with
   | Some params -> Printf.printf "tm:%s|%s=ok:%s\n" "/a/:x" "/a/b@c" (show_params params)
   | None -> Printf.printf "tm:%s|%s=none\n" "/a/:x" "/a/b@c");
  ()


let p1_match_all () =
  let methods = [ "GET"; "POST"; "PUT"; "PATCH"; "DELETE" ] in
  List.iteri
    (fun i r ->
      let concrete = p1_concrete r.path in
      (match match_route ~method_:r.method_ ~path:concrete with
       | Some (m, params) ->
           Printf.printf "mi:%d:%s %s=%s:%s\n" i r.method_ concrete m.operation
             (show_params params)
       | None -> Printf.printf "mi:%d:%s %s=none\n" i r.method_ concrete);
      let idx =
        let rec find j = function
          | [] -> 0
          | m :: _ when m = r.method_ -> j
          | _ :: rest -> find (j + 1) rest
        in
        find 0 methods
      in
      let wrong = List.nth methods ((idx + 1) mod List.length methods) in
      let shared =
        List.exists
          (fun (j, o) -> j <> i && o.path = r.path && o.method_ = wrong)
          (List.mapi (fun j o -> (j, o)) routes)
      in
      if shared then
        match match_route ~method_:wrong ~path:concrete with
        | Some (m, params) ->
            Printf.printf "mw:%d:%s %s=%s:%s\n" i wrong concrete m.operation
              (show_params params)
        | None -> Printf.printf "mw:%d:%s %s=none\n" i wrong concrete)
    routes
let p1_mq0 () =
  (match match_route ~method_:"GET" ~path:"/api/session/active" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/session/active" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/session/active");
  (match match_route ~method_:"GET" ~path:"/api/session/stats" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/session/stats" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/session/stats");
  (match match_route ~method_:"GET" ~path:"/api/experimental/session/stats" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/experimental/session/stats" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/experimental/session/stats");
  (match match_route ~method_:"GET" ~path:"/api/model/default" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/model/default" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/model/default");
  (match match_route ~method_:"GET" ~path:"/api/model/xyz" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/model/xyz" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/model/xyz");
  (match match_route ~method_:"GET" ~path:"/api/mcp/resource" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/mcp/resource" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/mcp/resource");
  (match match_route ~method_:"GET" ~path:"/api/permission/request" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/permission/request" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/permission/request");
  (match match_route ~method_:"GET" ~path:"/api/permission/saved" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/permission/saved" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/permission/saved");
  (match match_route ~method_:"PATCH" ~path:"/api/permission/saved/id1" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "PATCH" "/api/permission/saved/id1" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "PATCH" "/api/permission/saved/id1");
  (match match_route ~method_:"GET" ~path:"/api/experimental/artifacts/providers" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/experimental/artifacts/providers" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/experimental/artifacts/providers");
  (match match_route ~method_:"GET" ~path:"/api/experimental/artifacts/xyz" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/experimental/artifacts/xyz" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/experimental/artifacts/xyz");
  (match match_route ~method_:"POST" ~path:"/api/experimental/persistent-pty/shutdown" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "POST" "/api/experimental/persistent-pty/shutdown" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "POST" "/api/experimental/persistent-pty/shutdown");
  ()

let p1_mq1 () =
  (match match_route ~method_:"GET" ~path:"/api/experimental/persistent-pty/shutdown" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/experimental/persistent-pty/shutdown" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/experimental/persistent-pty/shutdown");
  (match match_route ~method_:"GET" ~path:"/api/experimental/machine/file/read" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/experimental/machine/file/read" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/experimental/machine/file/read");
  (match match_route ~method_:"DELETE" ~path:"/api/experimental/machine/file" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "DELETE" "/api/experimental/machine/file" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "DELETE" "/api/experimental/machine/file");
  (match match_route ~method_:"GET" ~path:"/api/fs/read" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/fs/read" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/fs/read");
  (match match_route ~method_:"GET" ~path:"/api/fs/read/" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/fs/read/" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/fs/read/");
  (match match_route ~method_:"GET" ~path:"/api/fs/read/a/b.txt" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/fs/read/a/b.txt" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/fs/read/a/b.txt");
  (match match_route ~method_:"GET" ~path:"/api/experimental/skill/s1/file" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/experimental/skill/s1/file" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/experimental/skill/s1/file");
  (match match_route ~method_:"GET" ~path:"/api/experimental/skill/s1/file/x/y" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/experimental/skill/s1/file/x/y" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/experimental/skill/s1/file/x/y");
  (match match_route ~method_:"GET" ~path:"/auth/connect/code1" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/auth/connect/code1" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/auth/connect/code1");
  (match match_route ~method_:"GET" ~path:"/auth/connect" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/auth/connect" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/auth/connect");
  (match match_route ~method_:"POST" ~path:"/api/rpc/r1/m1" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "POST" "/api/rpc/r1/m1" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "POST" "/api/rpc/r1/m1");
  (match match_route ~method_:"POST" ~path:"/api/experimental/generate/video" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "POST" "/api/experimental/generate/video" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "POST" "/api/experimental/generate/video");
  ()

let p1_mq2 () =
  (match match_route ~method_:"GET" ~path:"/api/experimental/generate/video" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/experimental/generate/video" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/experimental/generate/video");
  (match match_route ~method_:"GET" ~path:"/api/experimental/generate/video/v1" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/experimental/generate/video/v1" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/experimental/generate/video/v1");
  (match match_route ~method_:"GET" ~path:"/api/session/s1/message" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/session/s1/message" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/session/s1/message");
  (match match_route ~method_:"GET" ~path:"/api/session/s1/message/m1" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/session/s1/message/m1" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/session/s1/message/m1");
  (match match_route ~method_:"DELETE" ~path:"/api/session/s1/inbox/i1" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "DELETE" "/api/session/s1/inbox/i1" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "DELETE" "/api/session/s1/inbox/i1");
  (match match_route ~method_:"PUT" ~path:"/api/experimental/session/s1/instructions/entries/k1" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "PUT" "/api/experimental/session/s1/instructions/entries/k1" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "PUT" "/api/experimental/session/s1/instructions/entries/k1");
  (match match_route ~method_:"GET" ~path:"/api/pty/p1/connect" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/pty/p1/connect" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/pty/p1/connect");
  (match match_route ~method_:"POST" ~path:"/api/pty/p1/connect-token" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "POST" "/api/pty/p1/connect-token" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "POST" "/api/pty/p1/connect-token");
  (match match_route ~method_:"GET" ~path:"/api/pty/connect" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/pty/connect" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/pty/connect");
  (match match_route ~method_:"PUT" ~path:"/api/experimental/push/device/d1/session/s1" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "PUT" "/api/experimental/push/device/d1/session/s1" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "PUT" "/api/experimental/push/device/d1/session/s1");
  (match match_route ~method_:"GET" ~path:"/api/vcs/branch" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/vcs/branch" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/vcs/branch");
  (match match_route ~method_:"POST" ~path:"/api/worktree/refresh" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "POST" "/api/worktree/refresh" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "POST" "/api/worktree/refresh");
  ()

let p1_mq3 () =
  (match match_route ~method_:"DELETE" ~path:"/api/worktree/refresh" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "DELETE" "/api/worktree/refresh" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "DELETE" "/api/worktree/refresh");
  (match match_route ~method_:"GET" ~path:"/api/debug/location" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/debug/location" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/debug/location");
  (match match_route ~method_:"DELETE" ~path:"/api/debug/location" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "DELETE" "/api/debug/location" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "DELETE" "/api/debug/location");
  (match match_route ~method_:"POST" ~path:"/api/debug/location" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "POST" "/api/debug/location" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "POST" "/api/debug/location");
  (match match_route ~method_:"GET" ~path:"/api/config/shell" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/config/shell" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/config/shell");
  (match match_route ~method_:"GET" ~path:"/api/config/shells" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/config/shells" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/config/shells");
  (match match_route ~method_:"PATCH" ~path:"/api/config" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "PATCH" "/api/config" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "PATCH" "/api/config");
  (match match_route ~method_:"GET" ~path:"/api/integration/i1/connect/oauth/a1" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/integration/i1/connect/oauth/a1" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/integration/i1/connect/oauth/a1");
  (match match_route ~method_:"POST" ~path:"/api/integration/i1/connect/oauth/a1" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "POST" "/api/integration/i1/connect/oauth/a1" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "POST" "/api/integration/i1/connect/oauth/a1");
  (match match_route ~method_:"DELETE" ~path:"/api/integration/i1/connect/oauth/a1" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "DELETE" "/api/integration/i1/connect/oauth/a1" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "DELETE" "/api/integration/i1/connect/oauth/a1");
  (match match_route ~method_:"POST" ~path:"/api/integration/i1/connect/oauth/a1/complete" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "POST" "/api/integration/i1/connect/oauth/a1/complete" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "POST" "/api/integration/i1/connect/oauth/a1/complete");
  (match match_route ~method_:"POST" ~path:"/api/credential/c1/activate" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "POST" "/api/credential/c1/activate" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "POST" "/api/credential/c1/activate");
  ()

let p1_mq4 () =
  (match match_route ~method_:"POST" ~path:"/api/session/s1/form/f1/reply" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "POST" "/api/session/s1/form/f1/reply" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "POST" "/api/session/s1/form/f1/reply");
  (match match_route ~method_:"GET" ~path:"/api/shell/sh1/output" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/shell/sh1/output" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/shell/sh1/output");
  (match match_route ~method_:"GET" ~path:"/api/experimental/blob/b1/content" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/experimental/blob/b1/content" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/experimental/blob/b1/content");
  (match match_route ~method_:"POST" ~path:"/api/experimental/automation/au1/pause" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "POST" "/api/experimental/automation/au1/pause" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "POST" "/api/experimental/automation/au1/pause");
  (match match_route ~method_:"GET" ~path:"/api/agent/a1/" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/agent/a1/" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/agent/a1/");
  (match match_route ~method_:"GET" ~path:"//api//agent//a1" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "//api//agent//a1" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "//api//agent//a1");
  (match match_route ~method_:"GET" ~path:"/api/agent/a1#frag" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/agent/a1#frag" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/agent/a1#frag");
  (match match_route ~method_:"GET" ~path:"/api/agent/a%2Fb" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/agent/a%2Fb" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/agent/a%2Fb");
  (match match_route ~method_:"GET" ~path:"/api/agent/." with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/agent/." r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/agent/.");
  (match match_route ~method_:"GET" ~path:"/api/agent/.." with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/agent/.." r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/agent/..");
  (match match_route ~method_:"GET" ~path:"/api/agent/*" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/agent/*" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/agent/*");
  (match match_route ~method_:"GET" ~path:"/api/agent/:x" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/agent/:x" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/agent/:x");
  ()

let p1_mq5 () =
  (match match_route ~method_:"HEAD" ~path:"/api/agent" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "HEAD" "/api/agent" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "HEAD" "/api/agent");
  (match match_route ~method_:"OPTIONS" ~path:"/api/agent" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "OPTIONS" "/api/agent" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "OPTIONS" "/api/agent");
  (match match_route ~method_:"GET" ~path:"" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "");
  (match match_route ~method_:"GET" ~path:"/" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/");
  (match match_route ~method_:"" ~path:"/api/agent" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "" "/api/agent" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "" "/api/agent");
  (match match_route ~method_:"GET " ~path:"/api/agent" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET " "/api/agent" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET " "/api/agent");
  (match match_route ~method_:"GET" ~path:"/api/agent?" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/agent?" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/agent?");
  (match match_route ~method_:"GET" ~path:"/api/agent??x" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/agent??x" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/agent??x");
  (match match_route ~method_:"GET" ~path:"/api/agent?x?y" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/agent?x?y" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/agent?x?y");
  (match match_route ~method_:"POST" ~path:"/api/session" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "POST" "/api/session" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "POST" "/api/session");
  (match match_route ~method_:"GET" ~path:"/api/session" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/session" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/session");
  (match match_route ~method_:"DELETE" ~path:"/api/session" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "DELETE" "/api/session" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "DELETE" "/api/session");
  ()

let p1_mq6 () =
  (match match_route ~method_:"PUT" ~path:"/api/session" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "PUT" "/api/session" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "PUT" "/api/session");
  (match match_route ~method_:"GET" ~path:"/api/experimental" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/experimental" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/experimental");
  (match match_route ~method_:"GET" ~path:"/api/experimental/" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/experimental/" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/experimental/");
  (match match_route ~method_:"GET" ~path:"/api/experimental/flag?x=1" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/experimental/flag?x=1" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/experimental/flag?x=1");
  (match match_route ~method_:"GET" ~path:"/api/session/s1/context" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/session/s1/context" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/session/s1/context");
  (match match_route ~method_:"GET" ~path:"/api/experimental/session/s1/context/usage" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/experimental/session/s1/context/usage" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/experimental/session/s1/context/usage");
  (match match_route ~method_:"GET" ~path:"/api/session/s1/permission/p1" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "GET" "/api/session/s1/permission/p1" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "GET" "/api/session/s1/permission/p1");
  (match match_route ~method_:"POST" ~path:"/api/session/s1/permission/p1/reply" with
   | Some (r, params) -> Printf.printf "mq:%s %s=%s:%s\n" "POST" "/api/session/s1/permission/p1/reply" r.operation (show_params params)
   | None -> Printf.printf "mq:%s %s=none\n" "POST" "/api/session/s1/permission/p1/reply");
  ()


let p1_events_all () =
  List.iteri (fun i t -> Printf.printf "et:%d:%s\n" i t) event_types;
  List.iteri
    (fun i t ->
      Printf.printf "ep:%d:%s=%s/%s/%d\n" i t
        (if is_event_type t then "true" else "false")
        (if is_durable_event_type t then "true" else "false")
        (durable_version t))
    event_types
let p1_ex0 () =
  Printf.printf "ex:%s=%s/%s/%d\n" "rpc.a" (if is_event_type "rpc.a" then "true" else "false") (if is_durable_event_type "rpc.a" then "true" else "false") (durable_version "rpc.a");
  Printf.printf "ex:%s=%s/%s/%d\n" "rpc.." (if is_event_type "rpc.." then "true" else "false") (if is_durable_event_type "rpc.." then "true" else "false") (durable_version "rpc..");
  Printf.printf "ex:%s=%s/%s/%d\n" "rpc. " (if is_event_type "rpc. " then "true" else "false") (if is_durable_event_type "rpc. " then "true" else "false") (durable_version "rpc. ");
  Printf.printf "ex:%s=%s/%s/%d\n" "rpc.a.b.c" (if is_event_type "rpc.a.b.c" then "true" else "false") (if is_durable_event_type "rpc.a.b.c" then "true" else "false") (durable_version "rpc.a.b.c");
  Printf.printf "ex:%s=%s/%s/%d\n" "rpc.session.created" (if is_event_type "rpc.session.created" then "true" else "false") (if is_durable_event_type "rpc.session.created" then "true" else "false") (durable_version "rpc.session.created");
  Printf.printf "ex:%s=%s/%s/%d\n" "rpcx" (if is_event_type "rpcx" then "true" else "false") (if is_durable_event_type "rpcx" then "true" else "false") (durable_version "rpcx");
  Printf.printf "ex:%s=%s/%s/%d\n" "rpc." (if is_event_type "rpc." then "true" else "false") (if is_durable_event_type "rpc." then "true" else "false") (durable_version "rpc.");
  Printf.printf "ex:%s=%s/%s/%d\n" "rp" (if is_event_type "rp" then "true" else "false") (if is_durable_event_type "rp" then "true" else "false") (durable_version "rp");
  Printf.printf "ex:%s=%s/%s/%d\n" "session.created " (if is_event_type "session.created " then "true" else "false") (if is_durable_event_type "session.created " then "true" else "false") (durable_version "session.created ");
  Printf.printf "ex:%s=%s/%s/%d\n" " session.created" (if is_event_type " session.created" then "true" else "false") (if is_durable_event_type " session.created" then "true" else "false") (durable_version " session.created");
  Printf.printf "ex:%s=%s/%s/%d\n" "Session.created" (if is_event_type "Session.created" then "true" else "false") (if is_durable_event_type "Session.created" then "true" else "false") (durable_version "Session.created");
  Printf.printf "ex:%s=%s/%s/%d\n" "SESSION.CREATED" (if is_event_type "SESSION.CREATED" then "true" else "false") (if is_durable_event_type "SESSION.CREATED" then "true" else "false") (durable_version "SESSION.CREATED");
  ()

let p1_ex1 () =
  Printf.printf "ex:%s=%s/%s/%d\n" "session.createdx" (if is_event_type "session.createdx" then "true" else "false") (if is_durable_event_type "session.createdx" then "true" else "false") (durable_version "session.createdx");
  Printf.printf "ex:%s=%s/%s/%d\n" "xsession.created" (if is_event_type "xsession.created" then "true" else "false") (if is_durable_event_type "xsession.created" then "true" else "false") (durable_version "xsession.created");
  Printf.printf "ex:%s=%s/%s/%d\n" "session..created" (if is_event_type "session..created" then "true" else "false") (if is_durable_event_type "session..created" then "true" else "false") (durable_version "session..created");
  Printf.printf "ex:%s=%s/%s/%d\n" "session.created." (if is_event_type "session.created." then "true" else "false") (if is_durable_event_type "session.created." then "true" else "false") (durable_version "session.created.");
  Printf.printf "ex:%s=%s/%s/%d\n" "session.text.delta " (if is_event_type "session.text.delta " then "true" else "false") (if is_durable_event_type "session.text.delta " then "true" else "false") (durable_version "session.text.delta ");
  Printf.printf "ex:%s=%s/%s/%d\n" "session.text.delt" (if is_event_type "session.text.delt" then "true" else "false") (if is_durable_event_type "session.text.delt" then "true" else "false") (durable_version "session.text.delt");
  Printf.printf "ex:%s=%s/%s/%d\n" "session.tool.progressx" (if is_event_type "session.tool.progressx" then "true" else "false") (if is_durable_event_type "session.tool.progressx" then "true" else "false") (durable_version "session.tool.progressx");
  Printf.printf "ex:%s=%s/%s/%d\n" "session.deleted " (if is_event_type "session.deleted " then "true" else "false") (if is_durable_event_type "session.deleted " then "true" else "false") (durable_version "session.deleted ");
  Printf.printf "ex:%s=%s/%s/%d\n" "session.forkedx" (if is_event_type "session.forkedx" then "true" else "false") (if is_durable_event_type "session.forkedx" then "true" else "false") (durable_version "session.forkedx");
  Printf.printf "ex:%s=%s/%s/%d\n" "worktree.resolvedx" (if is_event_type "worktree.resolvedx" then "true" else "false") (if is_durable_event_type "worktree.resolvedx" then "true" else "false") (durable_version "worktree.resolvedx");
  Printf.printf "ex:%s=%s/%s/%d\n" "worktree.resolve" (if is_event_type "worktree.resolve" then "true" else "false") (if is_durable_event_type "worktree.resolve" then "true" else "false") (durable_version "worktree.resolve");
  Printf.printf "ex:%s=%s/%s/%d\n" "server.connected " (if is_event_type "server.connected " then "true" else "false") (if is_durable_event_type "server.connected " then "true" else "false") (durable_version "server.connected ");
  ()

let p1_ex2 () =
  Printf.printf "ex:%s=%s/%s/%d\n" "persistent-pty.added" (if is_event_type "persistent-pty.added" then "true" else "false") (if is_durable_event_type "persistent-pty.added" then "true" else "false") (durable_version "persistent-pty.added");
  Printf.printf "ex:%s=%s/%s/%d\n" "persistent_pty.added" (if is_event_type "persistent_pty.added" then "true" else "false") (if is_durable_event_type "persistent_pty.added" then "true" else "false") (durable_version "persistent_pty.added");
  Printf.printf "ex:%s=%s/%s/%d\n" "installation.update-available" (if is_event_type "installation.update-available" then "true" else "false") (if is_durable_event_type "installation.update-available" then "true" else "false") (durable_version "installation.update-available");
  Printf.printf "ex:%s=%s/%s/%d\n" "installation.update_available" (if is_event_type "installation.update_available" then "true" else "false") (if is_durable_event_type "installation.update_available" then "true" else "false") (durable_version "installation.update_available");
  Printf.printf "ex:%s=%s/%s/%d\n" "experimental.mcp.event" (if is_event_type "experimental.mcp.event" then "true" else "false") (if is_durable_event_type "experimental.mcp.event" then "true" else "false") (durable_version "experimental.mcp.event");
  Printf.printf "ex:%s=%s/%s/%d\n" "experimental.mcp.eventx" (if is_event_type "experimental.mcp.eventx" then "true" else "false") (if is_durable_event_type "experimental.mcp.eventx" then "true" else "false") (durable_version "experimental.mcp.eventx");
  Printf.printf "ex:%s=%s/%s/%d\n" "mcp.status.changed" (if is_event_type "mcp.status.changed" then "true" else "false") (if is_durable_event_type "mcp.status.changed" then "true" else "false") (durable_version "mcp.status.changed");
  Printf.printf "ex:%s=%s/%s/%d\n" "tui.toast.show" (if is_event_type "tui.toast.show" then "true" else "false") (if is_durable_event_type "tui.toast.show" then "true" else "false") (durable_version "tui.toast.show");
  Printf.printf "ex:%s=%s/%s/%d\n" "env_secret.updated" (if is_event_type "env_secret.updated" then "true" else "false") (if is_durable_event_type "env_secret.updated" then "true" else "false") (durable_version "env_secret.updated");
  Printf.printf "ex:%s=%s/%s/%d\n" "env-secret.updated" (if is_event_type "env-secret.updated" then "true" else "false") (if is_durable_event_type "env-secret.updated" then "true" else "false") (durable_version "env-secret.updated");
  Printf.printf "ex:%s=%s/%s/%d\n" "session.asset.added" (if is_event_type "session.asset.added" then "true" else "false") (if is_durable_event_type "session.asset.added" then "true" else "false") (durable_version "session.asset.added");
  Printf.printf "ex:%s=%s/%s/%d\n" "session.step.first-token" (if is_event_type "session.step.first-token" then "true" else "false") (if is_durable_event_type "session.step.first-token" then "true" else "false") (durable_version "session.step.first-token");
  ()

let p1_ex3 () =
  Printf.printf "ex:%s=%s/%s/%d\n" "session.step.first_token" (if is_event_type "session.step.first_token" then "true" else "false") (if is_durable_event_type "session.step.first_token" then "true" else "false") (durable_version "session.step.first_token");
  Printf.printf "ex:%s=%s/%s/%d\n" "models-dev.refreshed" (if is_event_type "models-dev.refreshed" then "true" else "false") (if is_durable_event_type "models-dev.refreshed" then "true" else "false") (durable_version "models-dev.refreshed");
  Printf.printf "ex:%s=%s/%s/%d\n" "a" (if is_event_type "a" then "true" else "false") (if is_durable_event_type "a" then "true" else "false") (durable_version "a");
  Printf.printf "ex:%s=%s/%s/%d\n" "." (if is_event_type "." then "true" else "false") (if is_durable_event_type "." then "true" else "false") (durable_version ".");
  Printf.printf "ex:%s=%s/%s/%d\n" ".." (if is_event_type ".." then "true" else "false") (if is_durable_event_type ".." then "true" else "false") (durable_version "..");
  Printf.printf "ex:%s=%s/%s/%d\n" "session" (if is_event_type "session" then "true" else "false") (if is_durable_event_type "session" then "true" else "false") (durable_version "session");
  Printf.printf "ex:%s=%s/%s/%d\n" "session." (if is_event_type "session." then "true" else "false") (if is_durable_event_type "session." then "true" else "false") (durable_version "session.");
  Printf.printf "ex:%s=%s/%s/%d\n" ".session.created" (if is_event_type ".session.created" then "true" else "false") (if is_durable_event_type ".session.created" then "true" else "false") (durable_version ".session.created");
  Printf.printf "ex:%s=%s/%s/%d\n" "rpc.rrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrr" (if is_event_type "rpc.rrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrr" then "true" else "false") (if is_durable_event_type "rpc.rrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrr" then "true" else "false") (durable_version "rpc.rrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrr");
  ()


let p1_errors_mut () =
  List.iteri
    (fun i (name, _) ->
      List.iteri
        (fun v variant ->
          match error_status variant with
          | Some s -> Printf.printf "em:%d:%d=%d\n" i v s
          | None -> Printf.printf "em:%d:%d=none\n" i v)
        [ name ^ " "; " " ^ name; String.lowercase_ascii name ])
    errors
let p1_en0 () =
  (match error_status "sessionnotfounderror" with
   | Some s -> Printf.printf "en:%s=%d\n" "sessionnotfounderror" s
   | None -> Printf.printf "en:%s=none\n" "sessionnotfounderror");
  (match error_status "SessionNotFound" with
   | Some s -> Printf.printf "en:%s=%d\n" "SessionNotFound" s
   | None -> Printf.printf "en:%s=none\n" "SessionNotFound");
  (match error_status "SessionNotFoundError " with
   | Some s -> Printf.printf "en:%s=%d\n" "SessionNotFoundError " s
   | None -> Printf.printf "en:%s=none\n" "SessionNotFoundError ");
  (match error_status " SessionNotFoundError" with
   | Some s -> Printf.printf "en:%s=%d\n" " SessionNotFoundError" s
   | None -> Printf.printf "en:%s=none\n" " SessionNotFoundError");
  (match error_status "SessionNotFoundErrorx" with
   | Some s -> Printf.printf "en:%s=%d\n" "SessionNotFoundErrorx" s
   | None -> Printf.printf "en:%s=none\n" "SessionNotFoundErrorx");
  (match error_status "Error" with
   | Some s -> Printf.printf "en:%s=%d\n" "Error" s
   | None -> Printf.printf "en:%s=none\n" "Error");
  (match error_status "404" with
   | Some s -> Printf.printf "en:%s=%d\n" "404" s
   | None -> Printf.printf "en:%s=none\n" "404");
  (match error_status "UnknownError " with
   | Some s -> Printf.printf "en:%s=%d\n" "UnknownError " s
   | None -> Printf.printf "en:%s=none\n" "UnknownError ");
  ()

let p1_en1 () =
  (match error_status "unknownerror" with
   | Some s -> Printf.printf "en:%s=%d\n" "unknownerror" s
   | None -> Printf.printf "en:%s=none\n" "unknownerror");
  (match error_status "Worktree" with
   | Some s -> Printf.printf "en:%s=%d\n" "Worktree" s
   | None -> Printf.printf "en:%s=none\n" "Worktree");
  (match error_status "VcsInitNotSupported" with
   | Some s -> Printf.printf "en:%s=%d\n" "VcsInitNotSupported" s
   | None -> Printf.printf "en:%s=none\n" "VcsInitNotSupported");
  (match error_status "RpcInternal" with
   | Some s -> Printf.printf "en:%s=%d\n" "RpcInternal" s
   | None -> Printf.printf "en:%s=none\n" "RpcInternal");
  (match error_status "RpcErrorx" with
   | Some s -> Printf.printf "en:%s=%d\n" "RpcErrorx" s
   | None -> Printf.printf "en:%s=none\n" "RpcErrorx");
  (match error_status "Forbidden" with
   | Some s -> Printf.printf "en:%s=%d\n" "Forbidden" s
   | None -> Printf.printf "en:%s=none\n" "Forbidden");
  (match error_status "PtyNotFound" with
   | Some s -> Printf.printf "en:%s=%d\n" "PtyNotFound" s
   | None -> Printf.printf "en:%s=none\n" "PtyNotFound");
  ()

let p1_fn0 () =
  Printf.printf "fn:%s=%s\n" "agent.list " (p1_show_found (find_operation "agent.list "));
  Printf.printf "fn:%s=%s\n" " agent.list" (p1_show_found (find_operation " agent.list"));
  Printf.printf "fn:%s=%s\n" "AGENT.LIST" (p1_show_found (find_operation "AGENT.LIST"));
  Printf.printf "fn:%s=%s\n" "Agent.List" (p1_show_found (find_operation "Agent.List"));
  Printf.printf "fn:%s=%s\n" "agent..list" (p1_show_found (find_operation "agent..list"));
  Printf.printf "fn:%s=%s\n" "agent.list." (p1_show_found (find_operation "agent.list."));
  Printf.printf "fn:%s=%s\n" ".agent.list" (p1_show_found (find_operation ".agent.list"));
  Printf.printf "fn:%s=%s\n" "experimental.agent.list" (p1_show_found (find_operation "experimental.agent.list"));
  Printf.printf "fn:%s=%s\n" "experimental.experimental.flag.get" (p1_show_found (find_operation "experimental.experimental.flag.get"));
  Printf.printf "fn:%s=%s\n" "flag.get" (p1_show_found (find_operation "flag.get"));
  Printf.printf "fn:%s=%s\n" "config.update " (p1_show_found (find_operation "config.update "));
  Printf.printf "fn:%s=%s\n" "experimental.config.updatex" (p1_show_found (find_operation "experimental.config.updatex"));
  ()

let p1_fn1 () =
  Printf.printf "fn:%s=%s\n" "session.create" (p1_show_found (find_operation "session.create"));
  Printf.printf "fn:%s=%s\n" "experimental.session.create" (p1_show_found (find_operation "experimental.session.create"));
  Printf.printf "fn:%s=%s\n" "session.stats" (p1_show_found (find_operation "session.stats"));
  Printf.printf "fn:%s=%s\n" "experimental.session.stats" (p1_show_found (find_operation "experimental.session.stats"));
  Printf.printf "fn:%s=%s\n" "rpc.call" (p1_show_found (find_operation "rpc.call"));
  Printf.printf "fn:%s=%s\n" "experimental.rpc.call" (p1_show_found (find_operation "experimental.rpc.call"));
  Printf.printf "fn:%s=%s\n" "server.connect" (p1_show_found (find_operation "server.connect"));
  Printf.printf "fn:%s=%s\n" "experimental.server.connect" (p1_show_found (find_operation "experimental.server.connect"));
  Printf.printf "fn:%s=%s\n" "worktree.refresh" (p1_show_found (find_operation "worktree.refresh"));
  Printf.printf "fn:%s=%s\n" "experimental.worktree.refresh" (p1_show_found (find_operation "experimental.worktree.refresh"));
  Printf.printf "fn:%s=%s\n" "fs.read" (p1_show_found (find_operation "fs.read"));
  Printf.printf "fn:%s=%s\n" "experimental.fs.read" (p1_show_found (find_operation "experimental.fs.read"));
  ()


let p1_patterns () =
  List.iteri
    (fun i p ->
      let sum = ref 0 in
      String.iter (fun c -> sum := !sum + Char.code c) p;
      Printf.printf "pl:%d:%d:%d\n" i (String.length p) !sum)
    string_patterns

let p1_roundtrip () =
  List.iteri
    (fun i r ->
      (match match_template r.path r.path with
       | Some params -> Printf.printf "rt:%d=ok:%s\n" i (show_params params)
       | None -> Printf.printf "rt:%d=none\n" i);
      let parts = split_path r.path in
      Printf.printf "rs:%d=%d:%s\n" i (List.length parts)
        (String.concat ";" parts))
    routes

let p1_bytes () =
  let tab = "/a/b" ^ String.make 1 '\t' ^ "c" in
  let nl = "/a/b" ^ String.make 1 '\n' ^ "c" in
  let hi = "/a/" ^ String.make 1 (Char.chr 195) ^ String.make 1 (Char.chr 169) in
  Printf.printf "by:0=%d:%s\n" (List.length (split_path tab))
    (String.concat ";" (split_path tab) |> fun s -> string_of_int (String.length s));
  Printf.printf "by:1=%d:%d\n" (List.length (split_path nl))
    (String.length (String.concat ";" (split_path nl)));
  Printf.printf "by:2=%d:%d\n" (List.length (split_path hi))
    (String.length (String.concat ";" (split_path hi)));
  (match match_template "/a/:x" hi with
   | Some params ->
       Printf.printf "by:3=ok:%d\n" (String.length (List.assoc "x" params))
   | None -> Printf.printf "by:3=none\n");
  (match match_route ~method_:"GET" ~path:("/api/agent/" ^ String.make 1 (Char.chr 195) ^ String.make 1 (Char.chr 169)) with
   | Some (r, params) ->
       Printf.printf "by:4=%s:%d\n" r.operation
         (String.length (List.assoc "agentID" params))
   | None -> Printf.printf "by:4=none\n");
  Printf.printf "by:5=%s\n"
    (if is_event_type ("rpc." ^ String.make 1 (Char.chr 195)) then "true" else "false");
  Printf.printf "by:6=%s\n"
    (if is_event_type ("rpc" ^ String.make 1 (Char.chr 0) ^ "x") then "true" else "false");
  (match match_template "/a/:x" ("/a/b" ^ String.make 1 (Char.chr 0) ^ "c") with
   | Some params ->
       Printf.printf "by:7=ok:%d\n" (String.length (List.assoc "x" params))
   | None -> Printf.printf "by:7=none\n")

(* ---- P2 residual sections ---- *)
(* string_patterns regex matcher validation: lib/protocol.ml has
   no matcher, so the oracle validates the SLA matcher against a
   real regex engine. The JS patterns are translated to OCaml Str
   syntax: (?: -> \(, {n} expanded by repetition (Str has no
   interval syntax), \/ -> /. Str $ also matches before a final
   newline, so full consumption (match_end = length) is required
   to mirror JS $ = end-of-input. *)
let p2_hex_class = "[0-9a-fA-F]"
let p2_b64_class = "[A-Za-z0-9+/]"

let p2_regexps =
  List.map Str.regexp
    [
      "^[^/#]+/[^#]+\\(#[^#]+\\)?$";
      "^[^/#]+$";
      "^[^#]+$";
      "^#" ^ p2_hex_class ^ p2_hex_class ^ p2_hex_class ^ p2_hex_class
      ^ p2_hex_class ^ p2_hex_class ^ "$";
      "^[a-z0-9][a-z0-9._-]*$";
      "^[a-z][a-z0-9._-]*$";
      "^\\(" ^ p2_b64_class ^ p2_b64_class ^ p2_b64_class ^ p2_b64_class
      ^ "\\)*\\(" ^ p2_b64_class ^ p2_b64_class ^ "==\\|" ^ p2_b64_class
      ^ p2_b64_class ^ p2_b64_class ^ "=\\)?$";
    ]

let p2_pattern_match idx s =
  let r = List.nth p2_regexps idx in
  Str.string_match r s 0 && Str.match_end () = String.length s

let p2_hex s =
  let buf = Buffer.create (2 * String.length s) in
  String.iter (fun c -> Buffer.add_string buf (Printf.sprintf "%02x" (Char.code c))) s;
  Buffer.contents buf

let p2_std_toggle () =
  List.iteri
    (fun i r ->
      if not r.experimental then begin
        let t = p1_toggle_op r.operation in
        Printf.printf "ft2:%d:%s=%s\n" i t (p1_show_found (find_operation t))
      end)
    routes

let p2_wrong () =
  let methods = [ "GET"; "POST"; "PUT"; "PATCH"; "DELETE" ] in
  List.iteri
    (fun i r ->
      let concrete = p1_concrete r.path in
      let idx =
        let rec find j = function
          | [] -> 0
          | m :: _ when m = r.method_ -> j
          | _ :: rest -> find (j + 1) rest
        in
        find 0 methods
      in
      let wrong = List.nth methods ((idx + 1) mod List.length methods) in
      let shared =
        List.exists
          (fun (j, o) -> j <> i && o.path = r.path && o.method_ = wrong)
          (List.mapi (fun j o -> (j, o)) routes)
      in
      if not shared then
        (match match_route ~method_:wrong ~path:concrete with
         | Some (m, params) ->
             Printf.printf "mw2:%d:%s %s=%s:%s\n" i wrong concrete m.operation
               (show_params params)
         | None -> Printf.printf "mw2:%d:%s %s=none\n" i wrong concrete);
      if not r.experimental then
        List.iter
          (fun m ->
            if m <> r.method_ then
              match match_route ~method_:m ~path:concrete with
              | Some (hit, params) ->
                  Printf.printf "mw3:%d:%s %s=%s:%s\n" i m concrete
                    hit.operation (show_params params)
              | None -> Printf.printf "mw3:%d:%s %s=none\n" i m concrete)
          methods)
    routes

let p2_corpus =
  [
    "";
    "a";
    "abc";
    "a/b";
    "a/b#c";
    "a/b/c";
    "a/b#c/d";
    "/b";
    "a/";
    "a/#c";
    "a/b#";
    "a#b/c";
    "a/b#c#d";
    "#a/b";
    "a//b";
    "a/b/";
    "//";
    "a/b#c/d#e";
    "openai/gpt-4";
    "anthropic/claude-sonnet-4#beta";
    "a b/c d";
    "a/b c#d e";
    "./x";
    "../x";
    "a/./b";
    "a/../b";
    "a#b";
    "a b";
    "#";
    "/";
    "a#";
    "/a";
    "##";
    "a#b/c#d";
    "#a1B2c3";
    "#123456";
    "#abcdef";
    "#ABCDEF";
    "#12345";
    "#1234567";
    "123456";
    "#12345g";
    "#12345G";
    "#gggggg";
    "# abcde";
    "#abcde ";
    "##abcde";
    "#ab-cde";
    "#ab_cde";
    "#fedcba";
    "#FEDCBA";
    "9";
    "9abc";
    "a9._-";
    "a..b";
    "a--b";
    "a__b";
    "-abc";
    ".abc";
    "_abc";
    "Abc";
    "aBc";
    "a+b";
    "a=b";
    "z9";
    "0.0";
    "a.";
    "a-";
    "a_";
    "a0.1-2_3";
    "0";
    "00";
    "a0";
    "0a";
    "gpt-4.1";
    "claude-sonnet-4-5";
    "QQ==";
    "QUE=";
    "QUJD";
    "QUJDRA==";
    "QUJDREU=";
    "QUJDREVG";
    "Q";
    "QQ";
    "QQQ";
    "QQQQQ";
    "QQ=";
    "Q===";
    "====";
    "QQ==QQ==";
    "QUJD RA==";
    "+/+/";
    "+/+/";
    "ab-_";
    "QUJDRA";
    "QUJDRE";
    "====QQ";
    "aGVsbG8=";
    "aGVsbG8";
    "****";
    "QUJD****";
    "QUJDRA==\010";
    "QQ==\010";
    "abc\010";
    "#abcdef\010";
    "a\010b";
    "a\009b";
    "a\000b";
    "\255";
    "caf\195\169";
    "a/b\010";
    "\009QUJD";
    "QUJD\009";
    " a";
    "a ";
    " a/b ";
    "*";
    "?";
    "a?b";
    "a:b";
    "a;b";
    "a,b";
    "a@b";
    "a~b";
    "a%b";
    "a!b";
    "a$b";
    "a(b)";
    "a[b]";
    "a{b}";
    "a|b";
    "a\\b";
    "a'b";
    "a\"b";
    "a<b>";
    "a^b";
    "a`b";
    "a&b";
    "a*b";
    "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
    "provider/mmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmm";
    "QQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQ";
    "QQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQ=";
    "#aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
    "a/b#cccccccccccccccccccccccccccccccc";
    "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx/y";
    "QUJDQUJDQUJDQUJDQUJDQUJDQUJDQUJDQUJDQUJDQUJDQUJDQUJDQUJDQUJDQUJD";
    "QUJDQUJDQUJDQUJDQUJDQUJDQUJDQUJDQUJDQUJDQUJDQUJDQUJDQUJDQUJDQUE=";
    "\128\129";
    "a\127b";
    "\027[31m";
    "a\013b";
    "a\013\010b";
    "a/b\013c";
  ]

let p2_patterns_curated () =
  List.iteri
    (fun idx _ ->
      List.iter
        (fun s ->
          Printf.printf "pm:%d:%s=%s\n" idx (p2_hex s)
            (if p2_pattern_match idx s then "true" else "false"))
        p2_corpus)
    string_patterns

let p2_bits idx cases =
  String.concat ""
    (List.map (fun s -> if p2_pattern_match idx s then "1" else "0") cases)

let p2_patterns_sweeps () =
  let single = List.init 256 (fun b -> String.make 1 (Char.chr b)) in
  let alphabet =
    [ 'a'; 'A'; '0'; '/'; '#'; '.'; '_'; '-'; '='; '+'; 'g'; 'G'; ' ';
      '\t'; '\n'; '\000'; '\255'; 'z'; '9'; 'f' ]
  in
  let pairs =
    List.concat_map
      (fun a -> List.map (fun b -> String.make 1 a ^ String.make 1 b) alphabet)
      alphabet
  in
  let triples =
    List.concat_map
      (fun a ->
        List.concat_map
          (fun b ->
            List.map
              (fun c -> String.make 1 a ^ String.make 1 b ^ String.make 1 c)
              [ 'a'; '/'; '#'; '='; '0' ])
          [ 'a'; '/'; '#'; '='; '0'; '.' ])
      [ 'a'; '/'; '#'; '='; '0'; '.'; 'Q' ]
  in
  let rep c k = String.make k c in
  let lengths =
    List.concat_map
      (fun k ->
        [
          rep 'a' k;
          "#" ^ rep 'a' k;
          rep 'Q' k;
          rep 'Q' k ^ "=";
          rep 'Q' k ^ "==";
          "a/" ^ rep 'b' k;
          "a/b#" ^ rep 'c' k;
          rep '9' k;
          "a" ^ rep '.' k;
          rep 'f' k;
        ])
      (List.init 14 (fun k -> k))
  in
  List.iteri
    (fun idx _ ->
      Printf.printf "pb:%d:%s\n" idx (p2_bits idx single);
      Printf.printf "pp:%d:%s\n" idx (p2_bits idx pairs);
      Printf.printf "p3:%d:%s\n" idx (p2_bits idx triples);
      Printf.printf "pl2:%d:%s\n" idx (p2_bits idx lengths))
    string_patterns

let p2_pattern_text () =
  let samples =
    [
      (0, "openai/gpt-4#beta"); (0, "openai"); (1, "model"); (1, "a/b");
      (2, "a/b"); (2, "a#b"); (3, "#a1B2c3"); (3, "#xyz123");
      (4, "9lives._-"); (4, "-bad"); (5, "agent-1"); (5, "9agent");
      (6, "aGVsbG8="); (6, "aGVsbG8");
    ]
  in
  List.iter
    (fun (idx, s) ->
      Printf.printf "pt:%d:%s=%s\n" idx (p2_hex s)
        (if p2_pattern_match idx s then "true" else "false"))
    samples;
  List.iter
    (fun pat ->
      Printf.printf "ptx:%s=%s\n" (p2_hex pat) "false")
    [ ""; "^.*$"; "^[a-z]+$"; "a/b"; "^[^#]+"; "[^#]+$";
      "^[^/#]+/[^#]+(#[^#]+)?$"; "^#[0-9a-f]{6}$" ];
  List.iter
    (fun idx -> Printf.printf "pi:%d=%s\n" idx "false")
    [ -2; -1; 7; 8; 100 ]

let p2_all () =
  p2_std_toggle ();
  p2_wrong ();
  p2_patterns_curated ();
  p2_patterns_sweeps ();
  p2_pattern_text ()


let p1_all () =
  p1_rc ();
  p1_rc1 ();
  p1_rc2 ();
  p1_find_all ();
  p1_groups_all ();
  p1_gn0 ();
  p1_gn1 ();
  p1_census ();
  p1_sp0 ();
  p1_sp1 ();
  p1_sp2 ();
  p1_tm0 ();
  p1_tm1 ();
  p1_tm2 ();
  p1_tm3 ();
  p1_tm4 ();
  p1_tm5 ();
  p1_events_all ();
  p1_ex0 ();
  p1_ex1 ();
  p1_ex2 ();
  p1_ex3 ();
  p1_errors_mut ();
  p1_en0 ();
  p1_en1 ();
  p1_fn0 ();
  p1_fn1 ();
  p1_patterns ();
  p1_roundtrip ();
  p1_bytes ();
  p1_match_all ();
  p1_mq0 ();
  p1_mq1 ();
  p1_mq2 ();
  p1_mq3 ();
  p1_mq4 ();
  p1_mq5 ();
  p1_mq6 ()

let () =
  Printf.printf "routes=%d\n" (List.length routes);
  List.iteri show_route routes;
  Printf.printf "patterns=%d\n" (List.length string_patterns);
  List.iteri (fun i p -> Printf.printf "p:%d:%s\n" i p) string_patterns;
  let find_cases =
    [
      "agent.list";
      "experimental.artifacts.list";
      "artifacts.list";
      "experimental.config.update";
      "config.update";
      "experimental.flag.get";
      "session.form.create";
      "no.such.op";
      "";
    ]
  in
  List.iter
    (fun op ->
      match find_operation op with
      | Some r ->
          Printf.printf "f:%s=%s|%s|%s\n" op r.group r.method_ r.path
      | None -> Printf.printf "f:%s=none\n" op)
    find_cases;
  let group_cases =
    [ "server.agent"; "server.session"; "server.experimental"; "server.nope"; "" ]
  in
  List.iter
    (fun g ->
      let rs = routes_in_group g in
      Printf.printf "g:%s=%d:%s\n" g (List.length rs)
        (String.concat "," (List.map (fun r -> r.operation) rs)))
    group_cases;
  let split_cases = [ ""; "/"; "/a/b"; "a//b/"; "///"; "/api/agent/:agentID"; "a" ] in
  List.iter
    (fun p ->
      Printf.printf "s:%s=[%s]\n" p (String.concat ";" (split_path p)))
    split_cases;
  let template_cases =
    [
      ("/api/agent", "/api/agent");
      ("/api/agent/:agentID", "/api/agent/a1");
      ("/api/agent/:agentID", "/api/agent");
      ("/api/agent", "/api/agent/extra");
      ("/api/experimental/artifacts/:artifactID/view/*", "/api/experimental/artifacts/x/view/a/b/c");
      ("/api/experimental/artifacts/:artifactID/view/*", "/api/experimental/artifacts/x/view");
      ("/*", "/anything/here");
      ("/*", "");
      ("/*", "/");
      ("/a/*/b", "/a/*/b");
      ("/a/*/b", "/a/x/b");
      ("/a/:/b", "/a/zzz/b");
      ("/a/:x/:y", "/a/1/2");
      ("", "");
      ("", "/a");
      ("/a", "");
      ("/a/:x", "/a/");
      ("/A", "/a");
    ]
  in
  List.iter
    (fun (t, p) ->
      match match_template t p with
      | Some params -> Printf.printf "m:%s|%s=ok:%s\n" t p (show_params params)
      | None -> Printf.printf "m:%s|%s=none\n" t p)
    template_cases;
  let route_cases =
    [
      ("GET", "/api/agent");
      ("GET", "/api/agent/abc");
      ("POST", "/api/agent");
      ("GET", "/api/agent/abc?x=1&y=2");
      ("GET", "/api/agent/abc?");
      ("GET", "?/api/agent");
      ("DELETE", "/api/experimental/artifacts/id9");
      ("GET", "/api/experimental/artifacts/id9/view/deep/path");
      ("PATCH", "/api/experimental/config");
      ("GET", "/api/experimental/flag");
      ("GET", "/api/nope");
      ("get", "/api/agent");
      ("GET", "/api/session/s1/form/f2/reply");
      ("POST", "/api/session/s1/form/f2/reply");
      ("GET", "/api/agent//");
      ("GET", "api/agent");
    ]
  in
  List.iter
    (fun (m, p) ->
      match match_route ~method_:m ~path:p with
      | Some (r, params) ->
          Printf.printf "mr:%s %s=%s:%s\n" m p r.operation (show_params params)
      | None -> Printf.printf "mr:%s %s=none\n" m p)
    route_cases;
  Printf.printf "session_events=%d\n" (List.length session_event_types);
  List.iteri (fun i t -> Printf.printf "se:%d:%s\n" i t) session_event_types;
  Printf.printf "other_events=%d\n" (List.length other_event_types);
  List.iteri (fun i t -> Printf.printf "oe:%d:%s\n" i t) other_event_types;
  Printf.printf "durable_events=%d\n" (List.length durable_event_types);
  List.iteri (fun i t -> Printf.printf "de:%d:%s\n" i t) durable_event_types;
  Printf.printf "event_types=%d\n" (List.length event_types);
  let durable_cases =
    [
      "session.created";
      "session.usage.updated";
      "session.text.delta";
      "session.reasoning.delta";
      "session.tool.input.delta";
      "session.tool.progress";
      "session.compaction.delta";
      "worktree.resolved";
      "worktree.updated";
      "session.deleted";
      "bogus";
      "";
    ]
  in
  List.iter
    (fun t ->
      Printf.printf "d:%s=%s/%d\n" t
        (if is_durable_event_type t then "true" else "false")
        (durable_version t))
    durable_cases;
  let version_cases =
    [
      "session.deleted";
      "session.forked";
      "session.instructions.updated";
      "session.tool.success";
      "session.tool.failed";
      "session.created";
      "bogus";
    ]
  in
  List.iter (fun t -> Printf.printf "v:%s=%d\n" t (durable_version t)) version_cases;
  let event_cases =
    [
      "session.created";
      "server.connected";
      "rpc.foo";
      "rpc.";
      "rpc";
      "rpcx.y";
      "RPC.foo";
      "bogus";
      "";
      "session.status";
    ]
  in
  List.iter
    (fun t ->
      Printf.printf "e:%s=%s\n" t (if is_event_type t then "true" else "false"))
    event_cases;
  Printf.printf "errors=%d\n" (List.length errors);
  List.iter (fun (n, s) -> Printf.printf "er:%s=%d\n" n s) errors;
  let status_cases =
    [ "SessionNotFoundError"; "WorktreeError"; "VcsInitNotSupportedError"; "NopeError"; "" ]
  in
  List.iter
    (fun n ->
      match error_status n with
      | Some s -> Printf.printf "es:%s=%d\n" n s
      | None -> Printf.printf "es:%s=none\n" n)
    status_cases;
  p1_all ()
  ;
  p2_all ()
