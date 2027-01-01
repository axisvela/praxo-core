function snapshot = decode_worker(payload)
if isa(payload, 'uint8')
    payload = char(payload);
end
if ~ischar(payload) || ~isrow(payload)
    praxo.correlation.invalid('worker payload must be a JSON string');
end
if praxo.correlation.corr_helper('byte_len', payload) > 4096
    praxo.correlation.invalid('worker envelope exceeds byte budget');
end
try
    node = praxo.parse_json(payload);
catch
    praxo.correlation.invalid('worker payload is not valid JSON');
end
data = praxo.correlation.node_to_value(node);
snapshot = praxo.correlation.decode_envelope(data);
end
