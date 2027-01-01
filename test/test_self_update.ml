(* /update self-update engine: argument surface, version
   normalization, ococ-only target (never upstream). *)
open Ocaml_opencode_lib

let () =
  let parse = Self_update.parse_args in
  assert (parse "" = Ok Self_update.All);
  assert (parse "all" = Ok Self_update.All);
  assert (parse "main" = Ok (Self_update.Main None));
  assert (parse "main 0.1.251" = Ok (Self_update.Main (Some "0.1.251")));
  assert (parse "main v2.6.6-0.1.251" = Ok (Self_update.Main (Some "0.1.251")));
  assert (parse "251" = Ok (Self_update.Main (Some "0.1.251")));
  assert (parse "plugins" = Ok Self_update.Plugins);
  assert (parse "plugin cxu" = Ok (Self_update.Plugin "cxu"));
  assert (parse "check" = Ok Self_update.Check);
  assert (parse "status" = Ok Self_update.Status);
  assert (parse "cancel" = Ok Self_update.Cancel);
  (match parse "plugin nope" with Error _ -> () | Ok _ -> failwith "plugin");
  (match parse "bogus stuff" with Error _ -> () | Ok _ -> failwith "bogus");
  assert (Self_update.tag_of_version "0.1.253" = "v2.6.6-0.1.253");
  assert (Self_update.version_of_tag "v2.6.6-0.1.253" = "0.1.253");
  assert (Self_update.compare_versions "0.1.253" "0.1.252" > 0);
  assert (Self_update.compare_versions "0.1.252" "0.1.252" = 0);
  (* latest tag resolves through the ococ releases redirect *)
  let seen = ref "" in
  let tag =
    Self_update.latest_tag_with (fun url ->
        seen := url;
        Ok "https://github.com/layola13/ococ/releases/tag/v2.6.6-0.1.253")
  in
  assert (tag = Ok "v2.6.6-0.1.253");
  assert (!seen = "https://github.com/layola13/ococ/releases/latest");
  print_endline "self_update ok"
