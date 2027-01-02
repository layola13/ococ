(* Oracle substitute: Config_load.entry subset for
   config_wire differential (slice 20). Full
   lib/config_load.ml is 4273 lines; config_wire reads only
   the entry constructors and info. Type below verbatim from
   lib/config_load.ml lines 18-38. *)

type entry =
  | Document of { path : string option; info : Config.t }
  | Directory of string
  | Integration of {
      integration_id : string;
      organization : string option;
      info : Config.t;
    }
  | Wellknown of { integration_id : string; info : Config.t }
