function session = kelivela_session(client, sandbox, cleanup)
  session = struct('client', client, 'sandbox', sandbox, 'cleanup', cleanup);
end
