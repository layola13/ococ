(* AE11-S14-PRE oracle stub: Media_lowering attachment shape from
   lib/media_lowering.ml at e5af7620; attachments_of_files returns
   [] (real lowering reads files/media store; oracle rows avoid
   depending on attachment contents). *)

type attachment = {
  data : string;
  mime : string;
  source_uri : string option;
  source_inline : bool;
  stored_hash : string option;
  name : string option;
  description : string option;
  mention_text : string option;
  native : Message.json option;
}

type attachment_paths = (string * string) list

let attachments_of_files ?paths:_ _files = []
