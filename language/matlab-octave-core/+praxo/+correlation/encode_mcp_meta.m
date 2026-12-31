function meta = encode_mcp_meta(snapshot)
envelope = praxo.correlation.encode_envelope(snapshot);
meta = containers.Map('KeyType', 'char', 'ValueType', 'any');
meta('praxo.correlation/0.5.0') = envelope;
end
