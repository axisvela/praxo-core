function session = kelivela_open(endpoint, token, template_id, template_version, key)
  if nargin < 5, key = ''; end
  if isempty(key)
    error('praxo:kelivela', 'idempotencyKey is required');
  end
  client = kelivela_client(endpoint, token);
  sandbox = kelivela_create_sandbox(client, key, struct( ...
    'templateId', template_id, ...
    'templateVersion', template_version, ...
    'ttlSeconds', 60, ...
    'capabilities', {{'files.read', 'files.write', 'commands.execute'}}, ...
    'requirements', struct('network', 'deny', 'isolation', 'none')));
  sandbox = kelivela_wait_sandbox(client, sandbox.id, 30, false);
  if !strcmp(sandbox.state, 'ready')
    error('praxo:kelivela', 'sandbox is %s', sandbox.state);
  end
  session = praxo.kelivela_session(client, sandbox, 'destroy');
end
