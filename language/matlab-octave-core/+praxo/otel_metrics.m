function metrics = otel_metrics(endpoint, serviceName, transport, clock)
if nargin < 1 || isempty(endpoint)
    endpoint = 'http://127.0.0.1:4318/v1/metrics';
end
if nargin < 2 || isempty(serviceName), serviceName = 'praxo-core'; end
if nargin < 3, transport = []; end
if nargin < 4, clock = []; end
metrics = struct('endpoint', endpoint, 'serviceName', serviceName, ...
    'transport', transport, 'clock', clock);
end
