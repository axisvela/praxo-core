function labels = candidate_metric_labels_from_error(err)
item = praxo.candidate_failure('info', err);
labels = praxo.candidate_metric_labels(struct('code', item.code, ...
    'category', item.category, 'operation', item.operation));
end
