let () =
  try
    Praxo_spec04_run.run_all ()
  with
  | Praxo_contract04_config_types.Config_error rejection ->
      List.iter (fun diagnostic ->
        Printf.eprintf "SPEC04 config diagnostic %s path=%s %s\n%!"
          (Praxo_contract04_diag.pair diagnostic)
          (String.concat "." diagnostic.Praxo_contract04_diag.path)
          diagnostic.Praxo_contract04_diag.message) rejection.Praxo_contract04_config_types.diagnostics;
      Printf.eprintf "SPEC04 OCaml suite failed: %s\n%!"
        (Printexc.to_string (Praxo_contract04_config_types.Config_error rejection));
      exit 1
  | error ->
      Printf.eprintf "SPEC04 OCaml suite failed: %s\n%!" (Printexc.to_string error);
      exit 1
