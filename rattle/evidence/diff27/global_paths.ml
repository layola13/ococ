(* Oracle stub: Global_paths t/config/mkdir_p/current
   subset config_update touches. mkdir_p verbatim
   lib/global_paths.ml:64-73; current is a fake reading
   XHJ27_CONFIG (real current is of_env Sys.getenv_opt). *)
type t = { config : string }

let mkdir_p dir =
  let rec go path =
    if path = "" || path = "/" || path = "." then ()
    else if Sys.file_exists path then ()
    else begin
      go (Filename.dirname path);
      try Unix.mkdir path 0o755 with Unix.Unix_error _ -> ()
    end
  in
  go dir

let current () =
  {
    config =
      Option.value (Sys.getenv_opt "XHJ27_CONFIG")
        ~default:"/tmp/xhj_rattle27_cfg";
  }
