open Praxo_core

type diagnostic = Praxo_contract04_diag.diagnostic

type resource = {
  resource_label : string;
}

type mcp_server_binding = {
  mcp_id : string;
  mcp_binding : string;
  mcp_capabilities : string list;
}

type mcp_plan = {
  binding : mcp_server_binding;
  open_resource : (unit -> resource) option;
  close_resource : (resource -> unit) option;
}

type extension_plan = {
  plan_id : string;
  plan_version : string;
  plan_digest : string;
}

type extension_installer = {
  plan : string -> json -> extension_plan;
  verify : extension_plan -> bool;
  install : extension_plan -> resource;
  activate : resource -> unit;
  cleanup : resource -> unit;
}

type model_hints = {
  base_url : string;
  credential_env : string;
  timeout_ms : int;
}

type bindings = {
  model : (string -> string -> model_hints -> model) option;
  tool : (string -> string -> tool) option;
  policy : (string -> policy_hook) option;
  supports_capability : (string -> bool) option;
  capabilities : string list;
  mcp_planner : (string -> string -> mcp_plan) option;
  mcp_servers : (string * mcp_plan) list;
  supports_extension : (string -> bool) option;
  extension_installer : extension_installer option;
}

let default_bindings () = {
  model = None;
  tool = None;
  policy = None;
  supports_capability = None;
  capabilities = ["final-tool-reauthorization"];
  mcp_planner = None;
  mcp_servers = [];
  supports_extension = None;
  extension_installer = None;
}

exception Mcp_absent
exception Partial_resource of resource

type assembly_report = {
  mutable extensions : string list;
  mutable skipped_extensions : string list;
  mutable mcp_servers : string list;
  mutable skipped_mcp_servers : string list;
  revision : string;
  release_owned : unit -> diagnostic list;
  mutable release_started : bool;
  mutable release_cache : diagnostic list;
}

let make_report ~revision release_owned = {
  extensions = [];
  skipped_extensions = [];
  mcp_servers = [];
  skipped_mcp_servers = [];
  revision;
  release_owned;
  release_started = false;
  release_cache = [];
}

let release_report report =
  if report.release_started then report.release_cache
  else begin
    report.release_started <- true;
    report.release_cache <- report.release_owned ();
    report.release_cache
  end

type rejection = {
  diagnostics : diagnostic list;
  cleanup_diagnostics : diagnostic list;
  report : assembly_report option;
}

exception Config_error of rejection

let primary_code rejection =
  match rejection.diagnostics with
  | [] -> ""
  | diagnostic :: _ -> diagnostic.code

let make_rejection ?(cleanup_diagnostics = []) ?report diagnostics =
  { diagnostics; cleanup_diagnostics; report }

type assembly_handle = {
  options : Praxo_candidate.options;
  report : assembly_report;
  revision : string;
  definition_digest : string;
  mcp_resources : (string * resource) list;
  mutable closed : bool;
}

let handle_digest handle = handle.definition_digest
