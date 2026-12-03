#include "praxo/kelivela.hpp"

#include <atomic>
#include <chrono>
#include <stdexcept>
#include <thread>
#include <utility>

#include "praxo/errors.hpp"

namespace praxo {

namespace {

std::string trim_slashes(const std::string& value) {
    std::size_t length = value.size();
    while (length > 0 && value[length - 1] == '/') {
        --length;
    }
    return value.substr(0, length);
}

bool is_space(char value) {
    return value == ' ' || value == '\t' || value == '\n' || value == '\r';
}

std::string trim(const std::string& value) {
    std::size_t start = 0;
    std::size_t end = value.size();
    while (start < end && is_space(value[start])) ++start;
    while (end > start && is_space(value[end - 1])) --end;
    return value.substr(start, end - start);
}

std::string url_encode(const std::string& value) {
    static const char* hex = "0123456789ABCDEF";
    std::string out;
    out.reserve(value.size() * 3);
    for (unsigned char character : value) {
        if ((character >= 'A' && character <= 'Z') ||
            (character >= 'a' && character <= 'z') ||
            (character >= '0' && character <= '9') ||
            character == '-' || character == '_' || character == '.' ||
            character == '~') {
            out.push_back(static_cast<char>(character));
        } else {
            out.push_back('%');
            out.push_back(hex[character >> 4]);
            out.push_back(hex[character & 0x0F]);
        }
    }
    return out;
}

std::string base64_encode(const std::string& text) {
    static const char* alphabet =
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    std::string out;
    out.reserve(((text.size() + 2) / 3) * 4);
    for (std::size_t index = 0; index < text.size(); index += 3) {
        unsigned char first = static_cast<unsigned char>(text[index]);
        unsigned char second = index + 1 < text.size()
            ? static_cast<unsigned char>(text[index + 1]) : 0;
        unsigned char third = index + 2 < text.size()
            ? static_cast<unsigned char>(text[index + 2]) : 0;
        out.push_back(alphabet[first >> 2]);
        out.push_back(alphabet[((first & 0x03) << 4) | (second >> 4)]);
        out.push_back(index + 1 < text.size()
            ? alphabet[((second & 0x0F) << 2) | (third >> 6)] : '=');
        out.push_back(index + 2 < text.size() ? alphabet[third & 0x3F] : '=');
    }
    return out;
}

int base64_value(char character) {
    if (character >= 'A' && character <= 'Z') return character - 'A';
    if (character >= 'a' && character <= 'z') return character - 'a' + 26;
    if (character >= '0' && character <= '9') return character - '0' + 52;
    if (character == '+') return 62;
    if (character == '/') return 63;
    return -1;
}

std::string base64_decode(const std::string& text) {
    std::string out;
    out.reserve(text.size());
    unsigned int accumulator = 0;
    int bits = 0;
    for (char character : text) {
        if (character == '=' || is_space(character)) continue;
        int value = base64_value(character);
        if (value < 0) {
            throw PraxoError("KELIVELA_RESPONSE",
                             "kelivela: invalid base64 content");
        }
        accumulator = (accumulator << 6) | static_cast<unsigned int>(value);
        bits += 6;
        if (bits >= 8) {
            bits -= 8;
            out.push_back(static_cast<char>((accumulator >> bits) & 0xFF));
        }
    }
    return out;
}

std::string endpoint_host(const std::string& endpoint) {
    std::size_t start = endpoint.find("://");
    if (start == std::string::npos) return "";
    start += 3;
    if (start < endpoint.size() && endpoint[start] == '[') {
        std::size_t close = endpoint.find(']', start);
        if (close == std::string::npos) return "";
        return endpoint.substr(start, close - start + 1);
    }
    std::size_t end = start;
    while (end < endpoint.size() && endpoint[end] != '/' &&
           endpoint[end] != ':' && endpoint[end] != '?' &&
           endpoint[end] != '#') {
        ++end;
    }
    return endpoint.substr(start, end - start);
}

void validate_config(const KelivelaConfig& config) {
    bool https = config.endpoint.rfind("https://", 0) == 0;
    bool http = config.endpoint.rfind("http://", 0) == 0;
    if (!https && !http) {
        throw PraxoError("KELIVELA_INVALID_CONFIG",
                         "kelivela: endpoint must use https or loopback http");
    }
    if (http) {
        std::string host = endpoint_host(config.endpoint);
        bool loopback = host == "localhost" || host == "::1" ||
                        host == "[::1]";
        if (!loopback && host.rfind("127.", 0) == 0) {
            loopback = true;
            for (char character : host) {
                if (!((character >= '0' && character <= '9') ||
                      character == '.')) {
                    loopback = false;
                }
            }
        }
        if (!loopback) {
            throw PraxoError("KELIVELA_INVALID_CONFIG",
                             "kelivela: plain http is limited to loopback");
        }
    }
    if (config.endpoint.find('?') != std::string::npos ||
        config.endpoint.find('#') != std::string::npos) {
        throw PraxoError("KELIVELA_INVALID_CONFIG",
                         "kelivela: endpoint must not contain credentials, query, or fragment");
    }
    std::size_t authority = config.endpoint.find("://");
    if (authority != std::string::npos) {
        authority += 3;
        std::size_t slash = config.endpoint.find('/', authority);
        std::string part = config.endpoint.substr(
            authority, slash == std::string::npos
                ? std::string::npos : slash - authority);
        if (part.find('@') != std::string::npos) {
            throw PraxoError("KELIVELA_INVALID_CONFIG",
                             "kelivela: endpoint must not contain credentials, query, or fragment");
        }
    }
    if (config.token.empty() || config.template_id.empty() ||
        config.template_version.empty()) {
        throw PraxoError("KELIVELA_INVALID_CONFIG",
                         "kelivela: token, template id and version are required");
    }
    if (config.ttl_seconds <= 0 || config.ttl_seconds > 86400) {
        throw PraxoError("KELIVELA_INVALID_CONFIG",
                         "kelivela: ttl must be within (0, 86400]");
    }
    if (config.cleanup != "destroy" && config.cleanup != "detach") {
        throw PraxoError("KELIVELA_INVALID_CONFIG",
                         "kelivela: cleanup must be destroy or detach");
    }
    if (config.capabilities.empty()) {
        throw PraxoError("KELIVELA_INVALID_CONFIG",
                         "kelivela: at least one capability is required");
    }
}

std::string error_code(const std::string& code) {
    if (code.empty()) return "KELIVELA_HTTP";
    if (code == "NOT_FOUND") return "KELIVELA_NOT_FOUND";
    if (code == "PERMISSION_DENIED") return "KELIVELA_PERMISSION_DENIED";
    if (code == "DEADLINE_EXCEEDED") return "KELIVELA_DEADLINE_EXCEEDED";
    if (code == "CONFLICT") return "KELIVELA_CONFLICT";
    if (code == "UNAUTHENTICATED") return "KELIVELA_UNAUTHENTICATED";
    if (code == "INVALID_ARGUMENT") return "KELIVELA_INVALID_ARGUMENT";
    return "KELIVELA_ERROR";
}

PraxoError api_error(int status, const std::string& body) {
    std::string code;
    std::string message;
    try {
        Json value = Json::parse(body);
        const Json& error = value.at("error");
        if (error.at("code").is_string()) code = error.at("code").as_string();
        if (error.at("message").is_string()) {
            message = error.at("message").as_string();
        }
    } catch (...) {
    }
    if (code.empty()) {
        return PraxoError("KELIVELA_HTTP",
                          "kelivela: HTTP " + std::to_string(status));
    }
    if (message.empty()) message = "request failed";
    return PraxoError(error_code(code), "kelivela: " + code + ": " + message);
}

std::string next_key(const KelivelaConfig& config) {
    static std::atomic<unsigned long long> counter{0};
    if (config.idempotency_key) return config.idempotency_key();
    auto micros = std::chrono::duration_cast<std::chrono::microseconds>(
        std::chrono::system_clock::now().time_since_epoch()).count();
    return std::to_string(micros) + "-" + std::to_string(++counter);
}

Json request(const KelivelaConfig& config, const std::string& method,
             const std::string& path,
             const std::vector<std::pair<std::string, std::string>>& query = {},
             const Json& body = Json(nullptr),
             const std::string& key = "") {
    if (!config.transport) {
        throw PraxoError("KELIVELA_HTTP",
                         "kelivela: inject a transport; no HTTP client is bundled");
    }
    std::string url = trim_slashes(config.endpoint) + "/sandbox/v1" + path;
    if (!query.empty()) {
        std::string suffix;
        for (const auto& entry : query) {
            if (!suffix.empty()) suffix += "&";
            suffix += url_encode(entry.first) + "=" + url_encode(entry.second);
        }
        url += "?" + suffix;
    }
    KelivelaHttpRequest http_request{method, url, config.token, key,
                                     body.is_null() ? "" : body.dump()};
    KelivelaHttpResponse response = config.transport(http_request);
    if (response.status < 200 || response.status >= 300) {
        throw api_error(response.status, response.body);
    }
    if (trim(response.body).empty()) return Json::object();
    try {
        return Json::parse(response.body);
    } catch (...) {
        throw PraxoError("KELIVELA_RESPONSE", "kelivela: invalid response");
    }
}

Json wait_sandbox(const KelivelaConfig& config, const std::string& id,
                  int timeout_ms, bool closed) {
    auto deadline = std::chrono::steady_clock::now() +
                    std::chrono::milliseconds(timeout_ms);
    while (true) {
        Json value = request(config, "GET", "/sandboxes/" + url_encode(id));
        const Json& state = value.at("state");
        std::string text = state.is_string() ? state.as_string() : "";
        bool terminal = closed
            ? (text == "closed" || text == "failed" ||
               text == "cleanup_unknown")
            : (text == "ready" || text == "closed" || text == "failed" ||
               text == "cleanup_unknown");
        if (terminal) return value;
        if (std::chrono::steady_clock::now() >= deadline) {
            throw PraxoError("KELIVELA_TIMEOUT",
                             "kelivela: timed out waiting for sandbox");
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(50));
    }
}

Json wait_operation(const KelivelaConfig& config, const std::string& id,
                    int timeout_ms) {
    auto deadline = std::chrono::steady_clock::now() +
                    std::chrono::milliseconds(timeout_ms);
    while (true) {
        Json value = request(config, "GET", "/operations/" + url_encode(id));
        const Json& state = value.at("state");
        std::string text = state.is_string() ? state.as_string() : "";
        if (text == "succeeded" || text == "failed" || text == "canceled" ||
            text == "outcome_unknown") {
            return value;
        }
        if (std::chrono::steady_clock::now() >= deadline) {
            throw PraxoError("KELIVELA_TIMEOUT",
                             "kelivela: timed out waiting for operation");
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(50));
    }
}

std::string files_path(const std::string& id) {
    return "/sandboxes/" + url_encode(id) + "/files";
}

std::string argument(const Json& arguments, const std::string& name) {
    const Json& value = arguments.at(name);
    if (!value.is_string()) {
        throw PraxoError("KELIVELA_INVALID_ARGUMENT",
                         "kelivela: " + name + " is required");
    }
    return value.as_string();
}

std::vector<std::string> string_array(const Json& arguments,
                                      const std::string& name) {
    const Json& value = arguments.at(name);
    if (!value.is_array()) {
        throw PraxoError("KELIVELA_INVALID_ARGUMENT",
                         "kelivela: " + name + " is required");
    }
    std::vector<std::string> out;
    for (const Json& item : value.as_array()) {
        if (!item.is_string()) {
            throw PraxoError("KELIVELA_INVALID_ARGUMENT",
                             "kelivela: " + name + " must contain strings");
        }
        out.push_back(item.as_string());
    }
    return out;
}

}  // namespace

KelivelaConfig::KelivelaConfig(std::string endpoint, std::string token,
                               std::string template_id,
                               std::string template_version)
    : endpoint(std::move(endpoint)),
      token(std::move(token)),
      template_id(std::move(template_id)),
      template_version(std::move(template_version)) {
    idempotency_key = [] {
        static std::atomic<unsigned long long> counter{0};
        auto micros = std::chrono::duration_cast<std::chrono::microseconds>(
            std::chrono::system_clock::now().time_since_epoch()).count();
        return std::to_string(micros) + "-" + std::to_string(++counter);
    };
}

KelivelaSession kelivela_open(KelivelaConfig config,
                              const std::string& idempotency_key) {
    validate_config(config);
    if (idempotency_key.empty()) {
        throw PraxoError("KELIVELA_INVALID_ARGUMENT",
                         "kelivela: idempotency key is required");
    }
    Json body = Json::object();
    body["templateId"] = config.template_id;
    body["templateVersion"] = config.template_version;
    body["ttlSeconds"] = config.ttl_seconds;
    Json capabilities = Json::array();
    for (const std::string& item : config.capabilities) {
        capabilities.push_back(item);
    }
    body["capabilities"] = capabilities;
    Json requirements = Json::object();
    requirements["network"] = config.network;
    requirements["isolation"] = config.isolation;
    body["requirements"] = requirements;
    Json created = request(config, "POST", "/sandboxes", {}, body,
                           idempotency_key);
    const Json& id_value = created.at("id");
    if (!id_value.is_string() || id_value.as_string().empty()) {
        throw PraxoError("KELIVELA_RESPONSE",
                         "kelivela: create response has no sandbox id");
    }
    std::string id = id_value.as_string();
    Json sandbox = wait_sandbox(config, id, 30000, false);
    if (sandbox.at("state").as_string() != "ready") {
        throw PraxoError("KELIVELA_UNAVAILABLE",
                         "kelivela: sandbox is not ready");
    }
    KelivelaSession session;
    session.config = std::move(config);
    session.id = id;
    session.sandbox = sandbox;
    return session;
}

KelivelaSession kelivela_attach(KelivelaConfig config,
                                const std::string& sandbox_id) {
    validate_config(config);
    if (sandbox_id.empty()) {
        throw PraxoError("KELIVELA_INVALID_ARGUMENT",
                         "kelivela: sandbox id is required");
    }
    Json sandbox = request(config, "POST",
                           "/sandboxes/" + url_encode(sandbox_id) + "/attach");
    KelivelaSession session;
    session.config = std::move(config);
    session.id = sandbox.at("id").is_string()
        ? sandbox.at("id").as_string() : sandbox_id;
    session.sandbox = sandbox;
    return session;
}

std::string KelivelaSession::read(const std::string& path) const {
    Json value = request(config, "GET", files_path(id), {{"path", path}});
    const Json& content = value.at("contentBase64");
    if (!content.is_string()) {
        throw PraxoError("KELIVELA_RESPONSE",
                         "kelivela: read response has no content");
    }
    return base64_decode(content.as_string());
}

Json KelivelaSession::write(const std::string& path,
                            const std::string& content) const {
    Json body = Json::object();
    body["contentBase64"] = base64_encode(content);
    return request(config, "PUT", files_path(id), {{"path", path}}, body);
}

Json::Array KelivelaSession::list(const std::string& path) const {
    Json value = request(config, "GET",
                         "/sandboxes/" + url_encode(id) + "/entries",
                         {{"path", path}});
    const Json& entries = value.at("entries");
    return entries.is_array() ? entries.as_array() : Json::Array{};
}

void KelivelaSession::remove(const std::string& path, bool recursive) const {
    std::vector<std::pair<std::string, std::string>> query = {{"path", path}};
    if (recursive) query.push_back({"recursive", "true"});
    request(config, "DELETE", files_path(id), query);
}

Json KelivelaSession::execute(const std::vector<std::string>& argv,
                              const std::string& cwd,
                              int timeout_ms) const {
    if (argv.empty()) {
        throw PraxoError("KELIVELA_INVALID_ARGUMENT",
                         "kelivela: argv is required");
    }
    Json body = Json::object();
    body["kind"] = "command";
    Json values = Json::array();
    for (const std::string& item : argv) values.push_back(item);
    body["argv"] = values;
    body["timeoutMs"] = timeout_ms;
    if (!cwd.empty()) body["dir"] = cwd;
    Json operation = request(config, "POST",
                             "/sandboxes/" + url_encode(id) + "/operations",
                             {}, body, next_key(config));
    const Json& operation_id = operation.at("id");
    if (!operation_id.is_string() || operation_id.as_string().empty()) {
        throw PraxoError("KELIVELA_RESPONSE",
                         "kelivela: submit response has no operation id");
    }
    Json finished = wait_operation(config, operation_id.as_string(),
                                   timeout_ms + 5000);
    const Json& state = finished.at("state");
    if (!state.is_string() || state.as_string() != "succeeded") {
        const Json& error = finished.at("error");
        std::string code = error.at("code").is_string()
            ? error.at("code").as_string() : "";
        std::string suffix = code.empty() ? "" : " (" + code + ")";
        throw PraxoError("KELIVELA_OPERATION_FAILED",
                         "kelivela: operation ended " +
                         (state.is_string() ? state.as_string() : "") +
                         suffix);
    }
    return finished;
}

std::vector<std::shared_ptr<Tool>> KelivelaSession::tools() const {
    KelivelaSession snapshot = *this;
    return {
        std::make_shared<FuncTool>(
            "fs.read", "Read a UTF-8 file from the remote sandbox.",
            [snapshot](const Json& arguments) {
                std::string path = argument(arguments, "path");
                std::string data = snapshot.read(path);
                Json result = Json::object();
                result["path"] = path;
                result["content"] = data;
                result["bytes"] = static_cast<int>(data.size());
                return result;
            }),
        std::make_shared<FuncTool>(
            "fs.write", "Write a UTF-8 file in the remote sandbox.",
            [snapshot](const Json& arguments) {
                std::string path = argument(arguments, "path");
                std::string content = argument(arguments, "content");
                return snapshot.write(path, content);
            }),
        std::make_shared<FuncTool>(
            "fs.list", "List files in a remote sandbox directory.",
            [snapshot](const Json& arguments) {
                std::string path = arguments.at("path").is_string()
                    ? arguments.at("path").as_string() : "";
                Json result = Json::object();
                result["entries"] = Json::array();
                for (const Json& item : snapshot.list(path)) {
                    result["entries"].push_back(item);
                }
                return result;
            }),
        std::make_shared<FuncTool>(
            "fs.delete", "Delete a file or directory in the remote sandbox.",
            [snapshot](const Json& arguments) {
                std::string path = argument(arguments, "path");
                snapshot.remove(path,
                                arguments.at("recursive").is_bool() &&
                                arguments.at("recursive").as_bool());
                Json result = Json::object();
                result["path"] = path;
                result["status"] = "deleted";
                return result;
            }),
        std::make_shared<FuncTool>(
            "fs.execute", "Execute a command in the remote sandbox.",
            [snapshot](const Json& arguments) {
                std::vector<std::string> argv = arguments.at("command").is_array()
                    ? string_array(arguments, "command")
                    : string_array(arguments, "argv");
                std::string cwd = arguments.at("cwd").is_string()
                    ? arguments.at("cwd").as_string() : "";
                int timeout_ms = arguments.at("timeoutMs").is_number()
                    ? static_cast<int>(arguments.at("timeoutMs").as_number())
                    : 30000;
                Json operation = snapshot.execute(argv, cwd, timeout_ms);
                Json result = Json::object();
                result["exitCode"] = static_cast<int>(
                    operation.at("exitCode").is_number()
                        ? operation.at("exitCode").as_number() : 0);
                result["stdout"] = operation.at("stdout").is_string()
                    ? operation.at("stdout").as_string() : "";
                result["stderr"] = operation.at("stderr").is_string()
                    ? operation.at("stderr").as_string() : "";
                return result;
            }),
    };
}

Json KelivelaSession::close() const {
    if (config.cleanup == "detach") return sandbox;
    request(config, "POST", "/sandboxes/" + url_encode(id) + "/close", {},
            Json(nullptr), next_key(config));
    return wait_sandbox(config, id, 30000, true);
}

}  // namespace praxo
