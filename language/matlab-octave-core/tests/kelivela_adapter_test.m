function kelivela_adapter_test()
  root = fileparts(fileparts(mfilename('fullpath')));
  addpath(root);
  sdk = getenv('KELIVELA_OPEN_SDK_PATH');
  if isempty(sdk)
    error('KELIVELA_OPEN_SDK_PATH is required');
  end
  addpath(sdk);
  global kelivela_files;
  kelivela_files = struct();
  client = kelivela_client('http://127.0.0.1:18080', 'token', @fake_transport);
  session = praxo.kelivela_session(client, struct('id', 'sbx-1'), 'destroy');
  tools = praxo.kelivela_tools(session);
  names = cellfun(@(tool) tool.name, tools, 'UniformOutput', false);
  assert(isequal(sort(names), sort({'fs.read', 'fs.write', 'fs.list', 'fs.delete', 'fs.execute'})));
  tools{2}.invoke(struct('path', 'a.txt', 'content', 'hello'));
  assert(strcmp(tools{1}.invoke(struct('path', 'a.txt')).content, 'hello'));
  assert(strcmp(tools{5}.invoke(struct('command', {{'echo', 'ok'}})).stdout, 'ok'));
  tools{4}.invoke(struct('path', 'a.txt'));
  disp('Octave KELIVELA adapter self-test passed');
end

function [text, status] = fake_transport(method, url, headers, body)
  global kelivela_files;
  parsed = regexp(url, '^[^/]+//[^/]+(/[^?]*)(\?.*)?$', 'tokens', 'once');
  path = parsed{1};
  query = ''; if numel(parsed) > 1, query = parsed{2}; end
  target = regexprep(query, '^\?path=([^&]*).*$', '$1');
  send = @(s, p) deal(jsonencode(p), s);
  if !isempty(strfind(path, '/files'))
    key = strrep(target, '.', '_');
    if strcmp(method, 'PUT')
      payload = jsondecode(body);
      kelivela_files.(key) = payload.contentBase64;
      [text, status] = send(200, struct('path', target, 'name', target, 'size', 5));
    elseif strcmp(method, 'DELETE')
      kelivela_files = rmfield(kelivela_files, key);
      [text, status] = send(204, struct());
    else
      [text, status] = send(200, struct('path', target, 'name', target, ...
        'contentBase64', kelivela_files.(key)));
    end
  elseif !isempty(strfind(path, '/operations/'))
    [text, status] = send(200, struct('id', 'op-1', 'sandboxId', 'sbx-1', ...
      'kind', 'command', 'state', 'succeeded', 'exitCode', 0, 'stdout', 'ok'));
  elseif !isempty(strfind(path, '/operations'))
    [text, status] = send(202, struct('id', 'op-1', 'sandboxId', 'sbx-1', ...
      'kind', 'command', 'state', 'queued'));
  else
    [text, status] = send(200, struct('entries', {{}}));
  end
end
