(* AE11-S14-PRE oracle stub: Permission leaf surface copied from
   lib/permission.ml at e5af7620; no authorizer installed, so
   assert_leaf is Ok () exactly as the real module with no hook. *)

type leaf_request = {
  action : string;
  resources : string list;
  save : string list option;
  metadata : (string * Message.json) list;
}

let assert_leaf (_request : leaf_request) : (unit, string) result = Ok ()

let pending_tool_content : Message.tool_content list option ref = ref None
