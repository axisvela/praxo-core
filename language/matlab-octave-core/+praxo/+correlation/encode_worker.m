function payload = encode_worker(snapshot)
envelope = praxo.correlation.encode_envelope(snapshot);
payload = praxo.correlation.canonical_json(envelope);
if praxo.correlation.corr_helper('byte_len', payload) > 4096
    praxo.correlation.invalid('worker envelope exceeds byte budget');
end
end
