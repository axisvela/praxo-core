open Praxo_portable_config

let check condition message = if not condition then raise (Failure message)

let accepts_demo identifier = identifier = "acme.demo.v1"

let expect text expected_status expected_code =
  let got_status, report = validate text in
  check (got_status = expected_status) ("unexpected status " ^ report.code);
  check (report.code = expected_code) report.code

let () =
  let valid =
    {|{"localId":"agent:demo","core_config_version":"1.0","app":{"name":"Demo","description":"demo"},"model":{"id":"openai:gpt-5"},"observability":{"log_level":"info"},"profile":{"mode":"react","effort":"medium"},"tools":[{"name":"catalog.lookup","description":"lookup"}]}|}
  in
  let status, config, _ = load valid in
  check (status = Portable_ok) "valid status";
  check (config.model_id = "openai:gpt-5") "model id";
  check (config.log_level = "info") "log level";
  check (config.profile_mode = "react") "profile mode";
  check (allows_tool config "catalog.lookup") "allows declared tool";
  check (not (allows_tool config "catalog.delete")) "denies undeclared tool";

  let extension_config =
    {|{"localId":"agent:demo","core_config_version":"1.0","app":{"name":"Demo"},"model":{"id":"openai:gpt-5"},"extensions":[{"id":"acme.demo.v1","config":{"x":1}}]}|}
  in
  let ext_status, _ = validate ~known:accepts_demo extension_config in
  check (ext_status = Portable_ok) "extension accepted when known";
  expect extension_config Invalid_semantics "INVALID_SEMANTICS";

  expect {|{"localId":"a"}x|} Invalid_json "INVALID_JSON";
  expect
    {|{"localId":"a","localId":"b","core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"}}|}
    Invalid_json "INVALID_JSON";
  expect
    {|{"core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"}}|}
    Invalid_schema "INVALID_SCHEMA";
  expect
    {|{"localId":"a","core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"},"tools":[{"name":"bad/name"}]}|}
    Invalid_schema "INVALID_SCHEMA";
  expect
    {|{"localId":"a","core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"},"tools":[{"name":"t"},{"name":"t"}]}|}
    Invalid_schema "INVALID_SCHEMA";
  expect
    {|{"localId":"a","core_config_version":"1.0","app":{"name":"a"},"model":{"id":"m"}}|}
    Invalid_semantics "INVALID_SEMANTICS";
  expect
    {|{"localId":"a","core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"},"extensions":[{"id":"acme"}]}|}
    Invalid_schema "INVALID_SCHEMA";
  print_endline "OCaml portable config tests passed"
