(* oracle_src identity_wire.ml  *)
let provider_headers (service : Identity.service) ~identity ~headers =
  match service.token identity with
  | Error _ as error -> error
  | Ok token -> (
      match service.headers headers with
      | Error _ as error -> error
      | Ok filled ->
          Ok
            (Identity.request_headers ~identity ~token
               ~headers:(Option.value headers ~default:[])
               ~filled:(Option.value filled ~default:[])))

(* --- /connect sign-in registration (config/plugin/identity.ts
   + integration.ts offered/shared connections) --- *)


(* Shared sign-in groups an integration offers (integration.ts
   sharedSignIns): a provider naming an oidc identity lists that
   identity's credentials first, with its status. *)
