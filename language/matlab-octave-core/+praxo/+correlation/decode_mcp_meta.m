function snapshot = decode_mcp_meta(meta)
key = 'praxo.correlation/0.5.0';
if isstruct(meta) && isscalar(meta) && isfield(meta, 'kind') && ...
        isfield(meta, 'value')
    meta = praxo.correlation.node_to_value(meta);
end
if isa(meta, 'containers.Map')
    if ~isKey(meta, key)
        praxo.correlation.invalid('MCP _meta missing correlation entry');
    end
    envelope = meta(key);
elseif isstruct(meta) && isscalar(meta)
    if ~isfield(meta, key)
        praxo.correlation.invalid('MCP _meta missing correlation entry');
    end
    envelope = meta.(key);
else
    praxo.correlation.invalid('MCP _meta must be an object');
end
if isempty(envelope) && ~isstruct(envelope)
    praxo.correlation.invalid('MCP _meta correlation entry is null');
end
if isstruct(envelope) && isscalar(envelope) && isfield(envelope, 'kind') && ...
        isfield(envelope, 'value')
    envelope = praxo.correlation.node_to_value(envelope);
end
snapshot = praxo.correlation.decode_envelope(envelope);
end
