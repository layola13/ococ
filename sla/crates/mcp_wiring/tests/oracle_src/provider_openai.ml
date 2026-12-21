(* Oracle face: verbatim tool record from lib/provider_openai.ml. *)

type tool = {
  name : string;
  description : string;
  input_schema : Message.json;
  async_ : bool option;
  native : Message.json option;
  (* ToolDefinition.freeform (ai schema/tools.ts): declared input
     format; goes out as a custom tool only when the model's
     capabilities.tools.freeform accepts the format. *)
  freeform : Ai_freeform.format option;
}

let make_tool ~name ~description ~input_schema ?async_ ?native ?freeform () =
  { name; description; input_schema; async_; native; freeform }

