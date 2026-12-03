open Praxo_core

let string_field name = function
  | Object fields ->
      begin match List.assoc_opt name fields with
      | Some (String value) -> value
      | _ -> ""
      end
  | _ -> ""

let array_field name = function
  | Object fields ->
      begin match List.assoc_opt name fields with
      | Some (Array items) -> items
      | _ -> []
      end
  | _ -> []

let () =
  let files = Hashtbl.create 8 in
  let closed = ref false in
  let path = "notes.txt" in
  let files_url = "/files?path=" ^ path in
  let transport request =
    let url = request.http_url in
    let method_name = request.http_method in
    if method_name = "POST" && ends_with "/sandboxes" url then
      { http_status = 201;
        http_body = "{\"id\":\"sbx-demo\",\"state\":\"creating\"}" }
    else if method_name = "GET" &&
            ends_with "/sandboxes/sbx-demo" url then
      { http_status = 200;
        http_body =
          if !closed then "{\"id\":\"sbx-demo\",\"state\":\"closed\"}"
          else "{\"id\":\"sbx-demo\",\"state\":\"ready\"}" }
    else if method_name = "PUT" && ends_with files_url url then begin
      let payload = parse_json request.http_payload in
      Hashtbl.replace files path (string_field "contentBase64" payload);
      { http_status = 200;
        http_body =
          "{\"path\":\"notes.txt\",\"name\":\"notes.txt\",\"size\":23,\"version\":\"1\"}" }
    end
    else if method_name = "GET" && ends_with files_url url then begin
      let content =
        match Hashtbl.find_opt files path with Some value -> value | None -> "" in
      { http_status = 200;
        http_body =
          Printf.sprintf "{\"path\":\"notes.txt\",\"contentBase64\":\"%s\"}" content }
    end
    else if method_name = "GET" && ends_with "/entries?path=" url then
      if Hashtbl.length files = 0 then
        { http_status = 200; http_body = "{\"entries\":[]}" }
      else
        { http_status = 200;
          http_body =
            "{\"entries\":[{\"path\":\"notes.txt\",\"name\":\"notes.txt\",\"size\":23,\"isDir\":false}]}" }
    else if method_name = "DELETE" && ends_with files_url url then begin
      Hashtbl.remove files path;
      { http_status = 204; http_body = "" }
    end
    else if method_name = "POST" && ends_with "/operations" url then
      { http_status = 201;
        http_body = "{\"id\":\"op-demo\",\"state\":\"queued\"}" }
    else if method_name = "GET" && ends_with "/operations/op-demo" url then
      { http_status = 200;
        http_body =
          "{\"id\":\"op-demo\",\"state\":\"succeeded\",\"exitCode\":0,\"stdout\":\"sandbox-ok\",\"stderr\":\"\"}" }
    else if method_name = "POST" && ends_with "/close" url then begin
      closed := true;
      { http_status = 200;
        http_body = "{\"id\":\"sbx-demo\",\"state\":\"closing\"}" }
    end
    else failwith ("kelivela example: unexpected " ^ method_name ^ " " ^ url)
  in
  let config = Praxo_kelivela.kelivela_config
    "https://kelivela.example.com" "token" "reference" "1" transport in
  let session = Praxo_kelivela.kelivela_open config "run-demo" in
  let tools = Praxo_kelivela.kelivela_tools session in
  let invoke name arguments =
    match find_tool tools name with
    | Some tool -> tool.tool_invoke arguments
    | None -> failwith ("kelivela example: missing tool " ^ name)
  in
  ignore (invoke "fs.write" (Object [
    ("path", String path);
    ("content", String "hello from the sandbox");
  ]));
  let read = invoke "fs.read" (Object [("path", String path)]) in
  if string_field "content" read <> "hello from the sandbox" then
    failwith "kelivela example: read mismatch";
  let entries = array_field "entries" (invoke "fs.list" (Object [])) in
  if List.length entries <> 1 then
    failwith "kelivela example: list mismatch";
  let executed = invoke "fs.execute" (Object [
    ("command", Array [String "echo"; String "sandbox"]);
  ]) in
  if string_field "stdout" executed <> "sandbox-ok" then
    failwith "kelivela example: execute mismatch";
  ignore (invoke "fs.delete" (Object [("path", String path)]));
  let sandbox = Praxo_kelivela.kelivela_close session in
  if string_field "state" sandbox <> "closed" then
    failwith "kelivela example: close mismatch";
  print_endline "OCaml KELIVELA example passed"
