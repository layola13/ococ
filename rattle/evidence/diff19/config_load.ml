(* Oracle substitute: Config_load.entry type extract for
   slice 19. Verbatim from cat-sla lib/config_load.ml
   lines 18-31. managed_policy.ml matches on these four
   constructors only. *)

type entry =
  | Document of { path : string option; info : Config.t }
  | Directory of string
  (* ConfigIntegration.Document (config/integration.ts): Console
     document carrying organization for policy messages. *)
  | Integration of {
      integration_id : string;
      organization : string option;
      info : Config.t;
    }
  (* ConfigIntegration.WellKnownDocument: a document a well-known
     origin delivers; integration_id is the origin, so
     integration.use decides its providers by origin. *)
  | Wellknown of { integration_id : string; info : Config.t }
