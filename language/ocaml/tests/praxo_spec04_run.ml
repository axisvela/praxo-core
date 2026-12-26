module S = Praxo_spec04_support

let run_all () =
  Printf.printf "SPEC04 OCaml module=%s specRoot=%s\n%!"
    __FILE__ (S.spec_root ());
  S.check (Praxo_core.sdk_version = "0.23.0") "OCaml SDK version 0.23.0";
  S.check (Praxo_core.spec_version = "0.4.0") "OCaml SPEC_VERSION 0.4.0";
  Praxo_spec04_governance.governance_suite ();
  Praxo_spec04_configuration.configuration_suite ();
  Praxo_spec04_lifecycle.lifecycle_suite ();
  Praxo_spec04_delegation.delegation_suite ();
  Praxo_spec04_delegation_agent.delegation_agent_suite ();
  Printf.printf "SPEC04-OCAML-PASS governance=11 manifest=40 scenarios=8 traces=17 realAgent=11 legacy-isolation=1 token=spec04-ocaml-all-suites-passed\n%!"
