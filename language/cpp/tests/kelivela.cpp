#include <iostream>
#include <memory>
#include <stdexcept>
#include <string>
#include <vector>

#include "praxo/errors.hpp"
#include "praxo/kelivela.hpp"

using namespace praxo;

namespace {

void check(bool condition, const char* message) {
    if (!condition) throw std::runtime_error(message);
}

bool ends_with(const std::string& text, const std::string& suffix) {
    return text.size() >= suffix.size() &&
           text.compare(text.size() - suffix.size(), suffix.size(), suffix) == 0;
}

std::shared_ptr<Tool> find_tool(
    const std::vector<std::shared_ptr<Tool>>& tools,
    const std::string& name) {
    for (const auto& tool : tools) {
        if (tool->name() == name) return tool;
    }
    throw std::runtime_error("missing tool: " + name);
}

}  // namespace

int main() {
    try {
        std::vector<KelivelaHttpRequest> requests;
        std::string stored;
        bool closed = false;
        KelivelaTransport transport = [&](const KelivelaHttpRequest& request) {
            requests.push_back(request);
            auto send = [](int status, const std::string& body) {
                return KelivelaHttpResponse{status, body};
            };
            std::string path = request.url;
            std::string query;
            std::size_t query_start = path.find('?');
            if (query_start != std::string::npos) {
                query = path.substr(query_start + 1);
                path = path.substr(0, query_start);
            }
            if (request.method == "POST" && ends_with(path, "/sandboxes")) {
                return send(201, "{\"id\":\"sbx-1\",\"state\":\"creating\"}");
            }
            if (request.method == "GET" && ends_with(path, "/sandboxes/sbx-1")) {
                return send(200, closed
                    ? "{\"id\":\"sbx-1\",\"state\":\"closed\"}"
                    : "{\"id\":\"sbx-1\",\"state\":\"ready\"}");
            }
            if (request.method == "POST" && ends_with(path, "/sbx-3/attach")) {
                return send(200, "{\"id\":\"sbx-3\",\"state\":\"ready\"}");
            }
            if (request.method == "PUT" && ends_with(path, "/files")) {
                Json payload = Json::parse(request.body);
                stored = payload.at("contentBase64").as_string();
                return send(200,
                    "{\"path\":\"notes.txt\",\"name\":\"notes.txt\",\"version\":\"1\"}");
            }
            if (request.method == "GET" && ends_with(path, "/files")) {
                return send(200,
                    "{\"path\":\"notes.txt\",\"contentBase64\":\"" + stored + "\"}");
            }
            if (request.method == "DELETE" && ends_with(path, "/files")) {
                stored.clear();
                return send(204, "");
            }
            if (request.method == "GET" && ends_with(path, "/entries")) {
                return send(200,
                    "{\"entries\":[{\"path\":\"notes.txt\",\"name\":\"notes.txt\"}]}");
            }
            if (request.method == "POST" && ends_with(path, "/operations")) {
                return send(201, "{\"id\":\"op-1\",\"state\":\"queued\"}");
            }
            if (request.method == "GET" && ends_with(path, "/operations/op-1")) {
                return send(200,
                    "{\"id\":\"op-1\",\"state\":\"succeeded\",\"exitCode\":0,"
                    "\"stdout\":\"ok\",\"stderr\":\"\"}");
            }
            if (request.method == "POST" && ends_with(path, "/close")) {
                closed = true;
                return send(200, "{\"id\":\"sbx-1\",\"state\":\"closing\"}");
            }
            (void)query;
            return send(404, "{\"error\":{\"code\":\"NOT_FOUND\"}}");
        };

        KelivelaConfig config("https://kelivela.test", "token", "reference", "1");
        config.transport = transport;
        config.idempotency_key = [] { return std::string("test-key"); };
        KelivelaSession session = kelivela_open(config, "create-1");
        check(session.id == "sbx-1", "session id");
        check(requests.front().authorization == "token", "authorization");
        check(requests.front().idempotency_key == "create-1", "create key");
        check(requests.front().url ==
                  "https://kelivela.test/sandbox/v1/sandboxes",
              "create url");
        Json created = Json::parse(requests.front().body);
        check(created.at("templateId").as_string() == "reference", "template");
        check(created.at("capabilities").as_array().size() == 3, "capabilities");
        check(created.at("requirements").at("network").as_string() == "deny",
              "network");

        auto tools = session.tools();
        check(tools.size() == 5, "tool count");
        Json write_arguments = Json::object();
        write_arguments["path"] = "notes.txt";
        write_arguments["content"] = "hello";
        Json written = find_tool(tools, "fs.write")->invoke(write_arguments);
        check(written.at("version").as_string() == "1", "write");
        Json read_arguments = Json::object();
        read_arguments["path"] = "notes.txt";
        Json read = find_tool(tools, "fs.read")->invoke(read_arguments);
        check(read.at("content").as_string() == "hello", "read");
        Json listed = find_tool(tools, "fs.list")->invoke(Json::object());
        check(listed.at("entries").as_array().size() == 1, "list");
        Json command = Json::array();
        command.push_back("echo");
        command.push_back("ok");
        Json execute_arguments = Json::object();
        execute_arguments["command"] = command;
        Json executed = find_tool(tools, "fs.execute")->invoke(execute_arguments);
        check(executed.at("stdout").as_string() == "ok", "execute");
        Json delete_arguments = Json::object();
        delete_arguments["path"] = "notes.txt";
        Json deleted = find_tool(tools, "fs.delete")->invoke(delete_arguments);
        check(deleted.at("status").as_string() == "deleted", "delete");
        check(stored.empty(), "delete effect");

        std::string submit_key;
        for (const auto& request : requests) {
            if (request.method == "POST" && ends_with(request.url, "/operations")) {
                submit_key = request.idempotency_key;
            }
        }
        check(!submit_key.empty(), "operation key");

        Json sandbox = session.close();
        check(sandbox.at("state").as_string() == "closed", "close");
        std::string close_key;
        for (const auto& request : requests) {
            if (request.method == "POST" && ends_with(request.url, "/close")) {
                close_key = request.idempotency_key;
            }
        }
        check(!close_key.empty(), "close key");

        KelivelaSession attached = kelivela_attach(config, "sbx-3");
        check(attached.id == "sbx-3", "attach");

        KelivelaConfig denied("https://kelivela.test", "token", "reference", "1");
        denied.transport = [](const KelivelaHttpRequest&) {
            return KelivelaHttpResponse{403,
                "{\"error\":{\"code\":\"PERMISSION_DENIED\",\"message\":\"denied\"}}"};
        };
        bool denied_thrown = false;
        try {
            kelivela_open(denied, "key");
        } catch (const PraxoError& error) {
            denied_thrown = error.code() == "KELIVELA_PERMISSION_DENIED";
        }
        check(denied_thrown, "denied error code");

        KelivelaConfig invalid("http://example.com", "token", "reference", "1");
        invalid.transport = [](const KelivelaHttpRequest&) -> KelivelaHttpResponse {
            throw std::runtime_error("invalid transport called");
        };
        bool invalid_thrown = false;
        try {
            kelivela_open(invalid, "key");
        } catch (const PraxoError& error) {
            invalid_thrown = error.code() == "KELIVELA_INVALID_CONFIG";
        }
        check(invalid_thrown, "invalid config");

        int before = static_cast<int>(requests.size());
        closed = false;
        KelivelaConfig detach("https://kelivela.test", "token", "reference", "1");
        detach.cleanup = "detach";
        detach.transport = transport;
        KelivelaSession detach_session = kelivela_open(detach, "create-2");
        int after_open = static_cast<int>(requests.size());
        detach_session.close();
        check(static_cast<int>(requests.size()) == after_open,
              "detach does not close");
        check(after_open > before, "detach opened");

        std::cout << "C++ KELIVELA adapter tests passed\n";
        return 0;
    } catch (const std::exception& error) {
        std::cerr << error.what() << "\n";
        return 1;
    }
}
