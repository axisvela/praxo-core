#pragma once

#include <functional>
#include <memory>
#include <string>
#include <vector>

#include "praxo/agent.hpp"
#include "praxo/json.hpp"

namespace praxo {

struct KelivelaHttpRequest {
    std::string method;
    std::string url;
    std::string authorization;
    std::string idempotency_key;
    std::string body;
};

struct KelivelaHttpResponse {
    int status = 0;
    std::string body;
};

using KelivelaTransport =
    std::function<KelivelaHttpResponse(const KelivelaHttpRequest&)>;

struct KelivelaConfig {
    std::string endpoint;
    std::string token;
    std::string template_id;
    std::string template_version;
    int ttl_seconds = 60;
    std::vector<std::string> capabilities = {
        "files.read", "files.write", "commands.execute"};
    std::string network = "deny";
    std::string isolation = "none";
    std::string cleanup = "destroy";
    KelivelaTransport transport;
    std::function<std::string()> idempotency_key;

    KelivelaConfig() = default;
    KelivelaConfig(std::string endpoint, std::string token,
                   std::string template_id, std::string template_version);
};

class KelivelaSession {
public:
    KelivelaConfig config;
    std::string id;
    Json sandbox;

    std::string read(const std::string& path) const;
    Json write(const std::string& path, const std::string& content) const;
    Json::Array list(const std::string& path = "") const;
    void remove(const std::string& path, bool recursive = false) const;
    Json execute(const std::vector<std::string>& argv, const std::string& cwd = "", int timeout_ms = 30000) const;
    std::vector<std::shared_ptr<Tool>> tools() const;
    Json close() const;
};

KelivelaSession kelivela_open(KelivelaConfig config, const std::string& idempotency_key);
KelivelaSession kelivela_attach(KelivelaConfig config, const std::string& sandbox_id);

}  // namespace praxo
