(* Narrow face of lib/instructions.ml: the skill record and the
   helpers Tool_loop / the Skill leaf face use, verbatim. *)

type skill = {
  id : string;
  name : string;
  description : string option;
  autoinvoke : bool option;
  path : string;
  content : string;
  files : (string * string) list;
  origin_server : string option;
}

let origin_versions : (string, string) Hashtbl.t = Hashtbl.create 16

let register_origin_version id version =
  Hashtbl.replace origin_versions id version

let origin_version_of id = Hashtbl.find_opt origin_versions id

let instructions_text skill =
  match skill.origin_server with
  | Some server ->
      "This skill comes from MCP server \"" ^ server
      ^ "\", not from this machine.\n\n" ^ skill.content
  | None -> skill.content

let uri ?file id =
  match file with None -> "skill://" ^ id | Some file -> "skill://" ^ id ^ "/" ^ file

let is_uri value =
  String.length value >= 8 && String.sub value 0 8 = "skill://"
