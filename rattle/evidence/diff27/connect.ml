(* Oracle stub: Connect status/integration types,
   verbatim lib/connect.ml:25-34. *)
type status = Auth_models.status

type integration = {
  id : string;
  name : string;
  metadata_source : string option;
  methods : Auth_login.method_ list;
  connections : Auth_models.connection list;
  experimental_status : status option;
}
