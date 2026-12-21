(* Differential oracle for the port_owner crate. Runs the
   original lib/port_owner.ml (extracted verbatim from git
   e5af7620 by the runner). Pure rows call the module
   directly; describe / run_capture rows run for real with
   fake lsof / ps / producer scripts (runner fixture) on
   PATH, scripted through files under $FIXDIR and logging
   every argv to calls.log. Output escaping, mirrored in
   the SLA harness: backslash, \n, \r, \t named; other
   bytes < 32 or >= 127 as \xHH. *)

let fix = Sys.getenv "FIXDIR"

let esc s =
  let buf = Buffer.create (String.length s) in
  String.iter
    (fun c ->
      match c with
      | '\\' -> Buffer.add_string buf "\\\\"
      | '\n' -> Buffer.add_string buf "\\n"
      | '\r' -> Buffer.add_string buf "\\r"
      | '\t' -> Buffer.add_string buf "\\t"
      | c when Char.code c < 32 || Char.code c >= 127 ->
          Buffer.add_string buf (Printf.sprintf "\\x%02x" (Char.code c))
      | c -> Buffer.add_char buf c)
    s;
  Buffer.contents buf

let line label value = Printf.printf "%s=%s\n" label (esc value)
let b v = if v then "1" else "0"
let opt = function Some s -> s | None -> "-"
let opts l = String.concat "," l
let bits l = String.concat "" (List.map b l)

let listeners_s output =
  opts
    (List.map
       (fun (pid, addr) -> pid ^ "@" ^ addr)
       (Port_owner.listeners output))

let windows_s output =
  opts
    (List.map
       (fun (pid, port, addr) -> pid ^ "@" ^ addr ^ ":" ^ port)
       (Port_owner.windows_listeners output))

let write_file name content =
  let oc = open_out_bin (fix ^ "/" ^ name) in
  output_string oc content;
  close_out oc

(* Script the fake lsof/ps for one describe scenario. *)
let scenario lsof_out lsof_exit ps_out ps_exit =
  write_file "lsof_out" lsof_out;
  write_file "lsof_exit" (string_of_int lsof_exit);
  write_file "ps_out" ps_out;
  write_file "ps_exit" (string_of_int ps_exit)

let describe label ?hostname port =
  line label (opt (Port_owner.describe ?hostname port))

let () =
  Unix.putenv "PO_FIX" fix;
  (* PRE rows (ae11_s14pre oracle row set, verbatim cases) *)
  line "port_owner.listeners"
    (listeners_s "p123\nn*:4096\np456\nn127.0.0.1:4096\n");
  line "port_owner.windows_listeners"
    (windows_s
       "  TCP    0.0.0.0:4096    0.0.0.0:0    LISTENING    1234\n\
        \  TCP    [::1]:4097    [::]:0    LISTENING    5678\n\
        \  TCP    127.0.0.1:4098    127.0.0.1:5555    ESTABLISHED    9\n");
  line "port_owner.reserved_range"
    (opt (Port_owner.reserved_range "19405 19504 *\n20000 20010\n" 19450)
    ^ "/" ^ opt (Port_owner.reserved_range "19405 19504\n" 80));
  line "port_owner.matches"
    (b (Port_owner.matches "*" (Some "example.com"))
    ^ b (Port_owner.matches "127.0.0.1" (Some "localhost"))
    ^ b (Port_owner.matches "10.0.0.1" (Some "localhost"))
    ^ b (Port_owner.matches "10.0.0.1" None));
  line "port_owner.remedy_linux"
    (Port_owner.remedy (Some "PID 1234 (opencode serve)"));
  line "port_owner.remedy_windows"
    (Port_owner.remedy ~platform:"win32" (Some "PID 1234 opencode.exe"));
  line "port_owner.managed_message"
    (Port_owner.managed_message ~port:4096 ~hostname:"127.0.0.1"
       ~owner:"PID 1234 (opencode)" ());
  line "port_owner.managed_message_range"
    (Port_owner.managed_message ~port:19450 ~hostname:"127.0.0.1"
       ~range:"19405-19504" ());

  (* trim *)
  line "trim_spaces" (Port_owner.trim "  hello world  ");
  line "trim_bytes" (Port_owner.trim "\t\n\r\x0c x \x0b y \x0c\n");
  line "trim_empty" (Port_owner.trim "");
  line "trim_only" (Port_owner.trim " \t\n ");
  line "trim_none" (Port_owner.trim "x");

  (* split_ws *)
  let split_s s = String.concat "|" (Port_owner.split_ws s) in
  line "split_basic" (split_s "  a  b\tc \t d  ");
  line "split_empty"
    (string_of_int (List.length (Port_owner.split_ws " \t ")));
  line "split_keep_cr" (split_s "a\rb c\nd");
  line "split_tabs" (split_s "\t\ta\t\tb\t");

  (* digits *)
  line "digits"
    (bits
       (List.map Port_owner.digits
          [ "123"; ""; "12a"; " 12"; "007"; "+1"; "0" ]));

  (* matches *)
  let m addr host = Port_owner.matches addr host in
  line "matches_a"
    (bits
       [
         m "*" (Some "");
         m "127.0.0.1" (Some "[localhost]");
         m "::1" (Some "localhost");
         m "[::1]" (Some "localhost");
         m "[::1]" (Some "[::1]");
         m "::1" (Some "[::1]");
       ]);
  line "matches_b"
    (bits
       [
         m "example.com" (Some "example.com");
         m "EXAMPLE.com" (Some "example.com");
         m "localhost" (Some "127.0.0.1");
         m "" (Some "");
         m "[]" (Some "");
         m "[x]" (Some "x");
         m "x" (Some "[x]");
         m "*" None;
       ]);

  (* listeners *)
  line "listeners_nopid"
    (listeners_s "n*:4096\np111\nn127.0.0.1:4096\n");
  line "listeners_multi"
    (listeners_s "p1\nn*:80\nn[::1]:80\np2\nn10.0.0.1:81\n");
  line "listeners_colons" (listeners_s "p7\nnlocalhost\nn:4096\nna:b:c\n");
  line "listeners_short"
    (listeners_s "p\nn*:80\np9\nn\nn*:81\nx123\np10\nn*:82");
  line "listeners_pidtext" (listeners_s "pabc\nn*:80\np 12\nn*:81\n");
  line "listeners_cr" (listeners_s "p123\r\nn*:4096\r\n");
  line "listeners_empty" (listeners_s "");
  line "listeners_onlyp" (listeners_s "p123\n");

  (* windows_listeners *)
  line "win_proto"
    (windows_s
       "UDP 0.0.0.0:53 0.0.0.0:0 111\n\
        tcp 0.0.0.0:80 0.0.0.0:0 LISTENING 222\n\
        TCP 0.0.0.0:81 0.0.0.0:0 333\n\
        TCP 0.0.0.0:82 0.0.0.0:0 LISTENING EXTRA 444\n");
  line "win_foreign"
    (windows_s
       "TCP 1.2.3.4:80 5.6.7.8:0 LISTENING 10\n\
        TCP 1.2.3.4:81 5.6.7.8:00 LISTENING 11\n\
        TCP 1.2.3.4:82 5.6.7.8:10 LISTENING 12\n");
  line "win_pid"
    (windows_s
       "TCP 1.2.3.4:80 0.0.0.0:0 LISTENING abc\n\
        TCP 1.2.3.4:81 0.0.0.0:0 LISTENING 007\n\
        TCP 1.2.3.4:82 0.0.0.0:0 LISTENING 12a\n");
  line "win_addr"
    (windows_s
       "TCP [::]:4096 [::]:0 LISTENING 1\n\
        TCP [0.0.0.0]:4097 0.0.0.0:0 LISTENING 2\n\
        TCP 127.0.0.1: 0.0.0.0:0 LISTENING 3\n\
        TCP nocolon 0.0.0.0:0 LISTENING 4\n\
        TCP [::1]4096 [::]:0 LISTENING 5\n");
  line "win_tabs"
    (windows_s "\tTCP\t0.0.0.0:4096\t0.0.0.0:0\tLISTENING\t99\t\n");

  (* reserved_range *)
  let rr output port = opt (Port_owner.reserved_range output port) in
  line "range_bounds"
    (String.concat "/"
       [
         rr "100 200\n" 100;
         rr "100 200\n" 200;
         rr "100 200\n" 99;
         rr "100 200\n" 201;
       ]);
  line "range_single" (rr "8080 8080\n" 8080 ^ "/" ^ rr "8080 8080 *\n" 8080);
  line "range_zeros" (rr "00100 00200\n" 150);
  line "range_first" (rr "100 300\n150 250\n" 200);
  line "range_skip" (rr "100 110\n150 250\n" 200);
  line "range_bad_rows"
    (rr "abc def\n100 200 x\n100 200 * *\n100\n100 200\n" 150);
  line "range_reversed" (rr "200 100\n" 150);
  line "range_header"
    (rr
       "Protocol tcp Port Exclusion Ranges\n\nStart Port End Port\n\
        ---------- --------\n19405 19504 *\n"
       19450);
  line "range_crlf" (rr "100 200 *\r\n300 400\r\n" 350);
  line "range_tabs" (rr "\t100\t200\t*\t\n" 150);

  (* remedy *)
  let rem label platform owner =
    line label (Port_owner.remedy ~platform owner)
  in
  rem "rem_linux_none" "linux" None;
  rem "rem_linux_bun" "linux" (Some "PID 1234 (bun.exe)");
  rem "rem_darwin" "darwin" (Some "PID 1234 (bun.exe)");
  rem "rem_win32_upper" "WIN32" (Some "PID 1234 (bun.exe)");
  rem "rem_win_none" "win32" None;
  rem "rem_win_badowner" "win32" (Some "hello");
  rem "rem_win_pid_only" "win32" (Some "PID 1234");
  rem "rem_win_paren_empty" "win32" (Some "PID 1234 ()");
  rem "rem_win_bun" "win32" (Some "PID 1234 (bun.exe)");
  rem "rem_win_bun_upper" "win32" (Some "PID 1234 (BUN.EXE)");
  rem "rem_win_opencode" "win32" (Some "PID 1234 (opencode.exe)");
  rem "rem_win_opencode_cli" "win32" (Some "PID 1234 (opencode-cli.exe)");
  rem "rem_win_opencode_case" "win32" (Some "PID 1234 (OpenCode.EXE)");
  rem "rem_win_opencode_prefix" "win32" (Some "PID 1234 (opencodefoo.exe)");
  rem "rem_win_bunx" "win32" (Some "PID 1234 (bunx.exe)");
  rem "rem_win_bun_noexe" "win32" (Some "PID 1234 (bun)");
  rem "rem_win_other" "win32" (Some "PID 1234 (node.exe)");
  rem "rem_win_pid_nondigit" "win32" (Some "PID abc (bun.exe)");
  rem "rem_win_pid_space" "win32" (Some "PID 12 34 (bun.exe)");
  rem "rem_win_paren_extra" "win32" (Some "PID 1234 (bun.exe) extra");
  rem "rem_win_pid_zeros" "win32" (Some "PID 007 (bun.exe)");

  (* managed_message *)
  line "mm_no_owner"
    (Port_owner.managed_message ~port:4096 ~hostname:"127.0.0.1" ());
  line "mm_range_owner"
    (Port_owner.managed_message ~port:4096 ~hostname:"[::1]"
       ~owner:"PID 1 (bun.exe)" ~range:"4000-5000" ());
  line "mm_port0"
    (Port_owner.managed_message ~port:0 ~hostname:"localhost"
       ~owner:"another thing" ());

  (* collapse_ws *)
  line "collapse_basic" (Port_owner.collapse_ws "  a  b\tc  ");
  line "collapse_empty" (Port_owner.collapse_ws " \t ");
  line "collapse_keep" (Port_owner.collapse_ws "a\rb\nc");
  line "collapse_single" (Port_owner.collapse_ws "one");

  (* describe over fake lsof/ps on PATH *)
  scenario "p123\nn*:4096\n" 0 "opencode serve --port 4096\n" 0;
  describe "desc_basic" 4096;
  scenario "p111\nn10.0.0.1:4096\np222\nn127.0.0.1:4096\n" 0 "the cmd\n" 0;
  describe "desc_host_filter" ~hostname:"localhost" 4096;
  scenario "p111\nn127.0.0.1:4096\n" 0 "the cmd\n" 0;
  describe "desc_no_match" ~hostname:"example.com" 4096;
  scenario "p123\nn*:4096\n" 0 "" 0;
  describe "desc_ps_empty" 4096;
  scenario "p123\nn*:4096\n" 0 "  a   b\tc \n d  \n" 0;
  describe "desc_ps_ws" 4096;
  scenario "p123\nn*:4096\n" 0 (String.make 200 'a' ^ "\n") 0;
  describe "desc_trunc200" 4096;
  scenario "p123\nn*:4096\n" 0 (String.make 201 'a' ^ "\n") 0;
  describe "desc_trunc201" 4096;
  scenario "p123\nn*:4096\n" 0
    (String.make 130 'a' ^ "   " ^ String.make 130 'b' ^ "\n") 0;
  describe "desc_trunc_long" 4096;
  scenario "p123\nn*:4096\n" 1 "the cmd\n" 0;
  describe "desc_lsof_fail" 4096;
  scenario "" 0 "the cmd\n" 0;
  describe "desc_lsof_empty" 4096;
  scenario "p111\nn*:4096\np222\nn*:4096\n" 0 "first cmd\n" 0;
  describe "desc_first_match" 4096;
  scenario "p123\nn*:0\n" 0 "zero cmd\n" 0;
  describe "desc_port0" 0;
  scenario "p123\nn*:65535\n" 0 "" 1;
  describe "desc_ps_fail" 65535;

  (* run_capture over the fake producer on PATH *)
  let rc label argv =
    let out = Port_owner.run_capture argv in
    line label
      (string_of_int (String.length out) ^ ":" ^ out)
  in
  let producer out exit mode =
    write_file "producer_out" out;
    write_file "producer_exit" (string_of_int exit);
    Unix.putenv "PO_PRODUCER_MODE" mode
  in
  producer "  hello\nworld  \n" 0 "file";
  rc "rc_basic" [| "producer"; "x" |];
  producer "hello\n" 3 "file";
  rc "rc_nonzero" [| "producer"; "x" |];
  rc "rc_missing" [| "po-no-such-prog-xyz"; "x" |];
  producer "" 0 "file";
  rc "rc_empty" [| "producer"; "x" |];
  producer (String.make 1100000 'b') 0 "file";
  rc "rc_big" [| "producer"; "x" |];
  producer "" 0 "sigpipe";
  rc "rc_big_sigpipe" [| "producer"; "x" |];
  producer (String.make 1048576 'c' ^ "   ") 0 "file";
  rc "rc_exact1mb" [| "producer"; "x" |];
  producer (String.make 1048577 'd') 0 "file";
  rc "rc_just_over" [| "producer"; "x" |];

  (* every argv the original dispatched, in order *)
  let ic = open_in_bin (fix ^ "/calls.log") in
  let calls = ref [] in
  (try
     while true do
       calls := input_line ic :: !calls
     done
   with End_of_file -> ());
  close_in ic;
  line "calls_log" (String.concat ";" (List.rev !calls))
