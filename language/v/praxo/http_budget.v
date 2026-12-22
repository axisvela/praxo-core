module praxo

import net.http
import time

const http_response_limit = i64(16 * 1024 * 1024)
const http_stream_limit = i64(64 * 1024 * 1024)

const default_http_timeout_seconds = 60
const default_event_timeout_seconds = 30

struct HttpBudgetContext {
	limit i64
}

fn http_budget_progress(req &http.Request, chunk []u8, body_read_so_far u64, body_expected_size u64, status_code int) ! {
	_ = chunk
	_ = status_code
	ctx := unsafe { &HttpBudgetContext(req.user_ptr) }
	if ctx.limit > 0 && (body_read_so_far > u64(ctx.limit) || body_expected_size > u64(ctx.limit)) {
		return error('response body exceeds size limit')
	}
}

fn http_budget_fetch(mut config http.FetchConfig, limit i64, timeout_seconds int) !http.Response {
	mut ctx := HttpBudgetContext{
		limit: limit
	}
	timeout := i64(if timeout_seconds > 0 { timeout_seconds } else { default_http_timeout_seconds }) * time.second
	config.read_timeout = timeout
	config.write_timeout = timeout
	config.max_retries = 1
	config.user_ptr = voidptr(&ctx)
	config.on_progress_body = http_budget_progress
	config.allow_redirect = false
	return http.fetch(config)
}
