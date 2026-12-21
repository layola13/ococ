(* AE11-S14-PRE oracle stub: Models_catalog type shapes and
   empty_model/empty_provider copied from lib/models_catalog.ml at
   e5af7620; claude_context_caps is identity here (real transform
   caps context windows; oracle rows avoid depending on it). *)

type activation = Auto | Enabled | Disabled

type cost = {
  tier_size : int option;
  input : float;
  output : float;
  cache_read : float;
  cache_write : float;
}

type capabilities = {
  tools : bool;
  input : string list;
  output : string list;
  temperature : bool option;
  reasoning_updates : bool option;
  reasoning_block_binding : bool option;
  tools_async : bool option;
  tools_freeform : string list option;
  tools_updates : string list;
  system_updates : bool option;
}

type variant = {
  id : string;
  settings : Json.t option;
  headers : (string * string) list option;
  body : Json.t option;
}

type model_info = {
  id : string;
  model_id : string;
  provider_id : string;
  canonical : string option;
  type_ : string;
  family : string option;
  name : string;
  package : string option;
  settings : Json.t option;
  headers : (string * string) list option;
  body : Json.t option;
  capabilities : capabilities;
  variants : variant list;
  released : float;
  cost : cost list;
  status : string;
  enabled : bool;
  speed : (string * string * bool) option;
  promotion : (float * string) option;
  limit_context : int;
  limit_input : int option;
  limit_output : int;
}

type provider_info = {
  id : string;
  canonical : string option;
  integration_id : string option;
  name : string;
  activation : activation;
  package : string;
  settings : Json.t option;
  headers : (string * string) list option;
  body : Json.t option;
  identity : string option;
}

type snapshot = {
  provider : provider_info;
  models : model_info list;
  environment : string list;
}

type catalog = snapshot list

let empty_provider id =
  {
    id;
    canonical = None;
    integration_id = None;
    name = id;
    activation = Auto;
    package = "";
    settings = None;
    headers = None;
    body = None;
    identity = None;
  }

let empty_capabilities =
  {
    tools = true;
    input = [ "text"; "image" ];
    output = [ "text" ];
    temperature = None;
    reasoning_updates = None;
    reasoning_block_binding = None;
    tools_async = None;
    tools_freeform = None;
    tools_updates = [];
    system_updates = None;
  }

let empty_model provider_id id =
  {
    id;
    model_id = id;
    provider_id;
    canonical = None;
    type_ = "";
    family = None;
    name = id;
    package = None;
    settings = None;
    headers = None;
    body = None;
    capabilities = empty_capabilities;
    variants = [];
    released = 0.;
    cost = [];
    status = "active";
    enabled = true;
    speed = None;
    promotion = None;
    limit_context = 200_000;
    limit_input = None;
    limit_output = 32_000;
  }

let claude_context_caps catalog = catalog
