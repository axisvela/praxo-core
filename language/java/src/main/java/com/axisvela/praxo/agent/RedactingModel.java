package com.axisvela.praxo.agent;

import com.axisvela.praxo.middleware.ModelCall;
import com.axisvela.praxo.middleware.PiiMiddleware;
import com.axisvela.praxo.model.Model;
import com.axisvela.praxo.model.Request;
import com.axisvela.praxo.model.Response;

final class RedactingModel implements Model {
    private final Model base;
    private final PiiMiddleware middleware;

    RedactingModel(Model base, PiiMiddleware middleware) {
        this.base = base;
        this.middleware = middleware;
    }

    @Override
    public Response generate(Request request) throws Exception {
        ModelCall call = new ModelCall("", "", request);
        middleware.beforeModel(call);
        if (call.request == null) {
            throw new IllegalStateException("agent: redaction replaced request with null");
        }
        return base.generate(call.request);
    }
}
