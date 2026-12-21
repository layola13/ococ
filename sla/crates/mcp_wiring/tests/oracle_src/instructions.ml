(* Oracle face: mcp_summary verbatim from lib/instructions.ml. *)

type mcp_summary = {
  mcp_server : string;
  mcp_instructions : string;
  mcp_codemode : bool option;
}
