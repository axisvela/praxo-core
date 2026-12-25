#include "contract04_support.hpp"
#include "praxo/mcp.hpp"
#include <future>
#include <thread>
#include <mutex>

namespace s04 {
namespace {
Json definition() {
    auto r = fixture("configuration.json").at("document");
    r["agent"]["tools"] = Json::parse(R"([{"name":"read","binding":"mcp.read"}])");
    r["agent"]["governance"]["toolScope"]["mode"] = "all-registered";
    return r;
}
class Loopback {
public:
    explicit Loopback(bool http) : http_(http) {}
    Json exchange(const std::string& method, const Json& params) {
        Json request = Json::object();
        request["jsonrpc"] = "2.0";
        request["id"] = ++sequence_;
        request["method"] = method;
        request["params"] = params;
        std::string body = request.dump();
        std::string frame = http_ ? "POST /mcp HTTP/1.1\r\nContent-Length: " + std::to_string(body.size())
            + "\r\n\r\n" + body : body + "\n";
        return std::async(std::launch::async, [this, frame] {
            auto bytes = http_ ? frame.substr(frame.find("\r\n\r\n")+4) : frame;
            auto req = Json::parse(bytes);
            check(text(req,"jsonrpc") == "2.0", "loopback JSON-RPC framing");
            auto method = text(req,"method");
            Json response = Json::object();
            response["jsonrpc"] = "2.0";
            response["id"] = req.at("id");
            if (method == "initialize")
                response["result"] = Json::parse(R"({"protocolVersion":"2024-11-05","serverInfo":{"name":"loopback"}})");
            else if (method == "tools/list")
                response["result"] = Json::parse(R"({"tools":[{"name":"read","description":"loopback"}]})");
            else if (method == "tools/call") {
                ++calls;
                response["result"]["structuredContent"] = req.at("params").at("arguments");
            } else throw std::runtime_error("unexpected MCP method");
            auto decoded = Json::parse(response.dump());
            check(decoded.at("id") == req.at("id"), "loopback response correlation");
            return decoded.at("result");
        }).get();
    }
    std::atomic<int> calls{0};
private:
    bool http_;
    int sequence_ = 0;
};
}
void lifecycle() {
    int cases = 0;
    for (bool http : {false, true}) for (bool deny : {false, true}) {
        std::atomic<int> effects{0}, opened{0}, closed{0};
        auto loop = std::make_shared<Loopback>(http);
        auto client = std::make_shared<std::shared_ptr<McpClient>>();
        auto model = std::make_shared<ScriptModel>(tool_script());
        auto b = bindings(model, effects);
        b.mcp_server = [](const auto& id, const auto& binding) {
            return McpResolution{McpLookupStatus::Found, {id,binding,{"tools.list","tools.call"},true}};
        };
        b.open_transport = [&, client, loop](const auto&, const auto&) -> std::shared_ptr<void> {
            ++opened;
            *client = std::make_shared<McpClient>([loop](const auto& m, const auto& p) { return loop->exchange(m,p); });
            check((*client)->list_tools().size() == 1, "MCP discovery");
            return *client;
        };
        b.close_transport = [&, client](const auto& resource) {
            auto actual = std::static_pointer_cast<McpClient>(resource);
            actual->close();
            ++closed;
            return actual->closed();
        };
        b.tool = [client](const auto& name, const auto&) {
            return std::make_shared<FuncTool>(name,"bound MCP",[client](const Json& j) {
                return (*client)->call_tool("read",j);
            });
        };
        b.policy = [deny](const auto&) {
            return ConfigPolicy([deny](const Action& a) { return Decision{!deny || a.kind != "tool.invoke",""}; });
        };
        auto r = assemble(definition().dump(), b);
        check(r.ok() && opened == 1, "MCP assembled after preflight");
        bool rejected = false;
        try { r.assembly->run("mcp","go"); }
        catch (const PraxoError& e) { rejected = e.code() == "AGENT_POLICY_DENIED"; }
        check(rejected == deny && loop->calls == (deny ? 0 : 1), "MCP allow/deny");
        r.assembly->release();
        r.assembly->close();
        check(closed == 1, "owned close exactly once");
        ++cases;
    }
    std::atomic<int> effects{0}, opened{0};
    auto b = bindings(std::make_shared<StaticModel>("ok"), effects);
    b.open_transport = [&](const auto&, const auto&) { ++opened; return std::make_shared<int>(1); };
    b.close_transport = [](const auto&) { return true; };
    auto r = definition();
    r["agent"]["requirements"].push_back("unsupported");
    check(!assemble(r.dump(), b).ok() && opened == 0, "capability preflight zero opens");
    ++cases;
    r = definition();
    r["extensions"] = Json::parse(R"([{"id":"example.failure.v1"}])");
    b.extension_verify = [](const auto&) { return false; };
    check(!assemble(r.dump(), b).ok() && opened == 0, "extension plan preflight zero opens");
    ++cases;
    b.extension_verify = [](const auto&) { return true; };
    std::vector<std::string> closed;
    std::mutex mutex;
    auto doc = definition();
    auto second = doc["mcpServers"].as_array()[0];
    second["id"] = "second.v1";
    second["binding"] = "mcp.second";
    doc["mcpServers"].push_back(second);
    doc["extensions"] = r.at("extensions");
    b.mcp_server = [](const auto& id, const auto& binding) {
        return McpResolution{McpLookupStatus::Found, {id,binding,{"tools.list","tools.call"},true}};
    };
    b.open_transport = [](const auto& id, const auto&) { return std::make_shared<std::string>(id); };
    b.close_transport = [&](const auto& p) {
        std::lock_guard lock(mutex);
        closed.push_back(*std::static_pointer_cast<std::string>(p));
        return true;
    };
    b.extension_activate = [](const auto&, const auto&) { return false; };
    b.extension_cleanup = [&](const auto&, const auto&) {
        std::lock_guard lock(mutex);
        closed.push_back("extension");
        throw std::runtime_error("secondary cleanup");
        return false;
    };
    auto failure = assemble(doc.dump(), b);
    check(!failure.ok() && failure.diagnostics[0].code == "CONFIG_EXTENSION_UNRESOLVED",
          "primary activation failure retained");
    check(closed == std::vector<std::string>{"extension","second.v1","catalog.v1"}, "reverse rollback once");
    check(failure.diagnostics.size() == 2, "secondary cleanup diagnostic");
    ++cases;
    b.mcp_server = [](const auto& id, const auto& binding) {
        return McpResolution{McpLookupStatus::Found, {id,binding,{"tools.list","tools.call"},false}};
    };
    closed.clear();
    auto borrowed = assemble(definition().dump(), b);
    check(borrowed.ok(), "borrowed assembly");
    borrowed.assembly->close();
    check(closed.empty(), "borrowed resource never closed");
    ++cases;
    auto release = std::make_shared<std::promise<void>>();
    auto entered = std::make_shared<std::promise<void>>();
    class BlockingModel : public Model {
    public:
        std::shared_ptr<std::promise<void>> entered;
        std::shared_future<void> resume;
        Response generate(const Request&) override {
            entered->set_value();
            resume.wait();
            Response r; r.message = assistant_message("pinned"); return r;
        }
    };
    auto blocking = std::make_shared<BlockingModel>();
    blocking->entered = entered;
    blocking->resume = release->get_future().share();
    b.model = [blocking](const auto&, const auto&, const auto&) { return blocking; };
    b.mcp_server = [](const auto& id, const auto& binding) {
        return McpResolution{McpLookupStatus::Found, {id,binding,{"tools.list","tools.call"},true}};
    };
    auto pinned = assemble(definition().dump(), b);
    check(pinned.ok(), "pinned assembly");
    auto running = std::async(std::launch::async, [pinned] { return pinned.assembly->run("pin","go"); });
    entered->get_future().wait();
    auto revision = pinned.assembly->revision();
    pinned.assembly->close();
    check(closed.empty() && pinned.assembly->released(), "active revision retains lease");
    release->set_value();
    check(running.get().output == "pinned" && closed.size() == 1, "last pin releases once");
    check(pinned.assembly->revision() == revision, "revision stable");
    bool rejected = false;
    try { pinned.assembly->run("closed","go"); }
    catch (const PraxoError&) { rejected = true; }
    check(rejected, "released assembly rejects new run");
    ++cases;
    {
        auto gate = std::make_shared<std::promise<void>>();
        auto done = std::make_shared<std::promise<void>>();
        auto resume = gate->get_future().share();
        auto closed_count = std::make_shared<std::atomic<int>>(0);
        b.model = [](const auto&, const auto&, const auto&) {
            return std::make_shared<StaticModel>("ok");
        };
        b.close_transport = [resume, done, closed_count](const auto&) {
            resume.wait();
            ++*closed_count;
            done->set_value();
            return true;
        };
        ConfigLoadOptions options;
        options.cleanup_timeout_ms = 10;
        auto timed = assemble(definition().dump(), b, options);
        check(timed.ok(), "bounded cleanup assembly");
        auto diagnostics = timed.assembly->release();
        gate->set_value();
        done->get_future().wait();
        check(diagnostics.size() == 1 && diagnostics[0].stage == "cleanup"
              && *closed_count == 1, "bounded cleanup timeout retains owning task");
        timed.assembly->close();
        check(*closed_count == 1, "timed cleanup is not retried");
        ++cases;
    }
    {
        std::atomic<int> localEffects{0}, localOpened{0};
        auto host = bindings(std::make_shared<StaticModel>("ok"), localEffects);
        auto doc = definition();
        auto secondServer = doc["mcpServers"].as_array()[0];
        secondServer["id"] = "second.v1";
        secondServer["binding"] = "mcp.second.v1";
        doc["mcpServers"].push_back(secondServer);
        host.mcp_server = [](const auto& id, const auto& binding) {
            if (id == "second.v1") return McpResolution{};
            return McpResolution{McpLookupStatus::Found, {id, binding, {"tools.list", "tools.call"}, true}};
        };
        host.open_transport = [&](const auto&, const auto&) {
            ++localOpened; return std::make_shared<int>(1);
        };
        host.close_transport = [](const auto&) { return true; };
        auto r = assemble(doc.dump(), host);
        check(!r.ok() && localOpened == 0, "all MCP bindings resolved before any transport opens");
        ++cases;
    }
    {
        std::atomic<int> localEffects{0};
        std::vector<std::string> openedIds, closedIds;
        auto host = bindings(std::make_shared<StaticModel>("ok"), localEffects);
        auto doc = definition();
        auto secondServer = doc["mcpServers"].as_array()[0];
        secondServer["id"] = "second.v1";
        secondServer["binding"] = "mcp.second.v1";
        doc["mcpServers"].push_back(secondServer);
        host.mcp_server = [](const auto& id, const auto& binding) {
            return McpResolution{McpLookupStatus::Found, {id, binding, {"tools.list", "tools.call"}, true}};
        };
        host.open_transport = [&](const auto& id, const auto&) -> std::shared_ptr<void> {
            openedIds.push_back(id);
            if (id == "second.v1") return {};
            return std::make_shared<std::string>(id);
        };
        host.close_transport = [&](const auto& p) {
            closedIds.push_back(*std::static_pointer_cast<std::string>(p));
            return true;
        };
        auto r = assemble(doc.dump(), host);
        check(!r.ok() && r.diagnostics[0].code == "CONFIG_BINDING_UNRESOLVED",
              "partial open failure reports primary binding error");
        check(openedIds == std::vector<std::string>({"catalog.v1", "second.v1"}) && closedIds == std::vector<std::string>({"catalog.v1"}),
              "partial open failure closes already opened owned resource once");
        ++cases;
    }
    {
        std::atomic<int> localEffects{0};
        auto loop = std::make_shared<Loopback>(false);
        auto client = std::make_shared<std::shared_ptr<McpClient>>();
        auto model = std::make_shared<ScriptModel>(tool_script("read"));
        auto host = bindings(model, localEffects);
        host.mcp_server = [](const auto& id, const auto& binding) {
            return McpResolution{McpLookupStatus::Found, {id, binding, {"tools.list", "tools.call"}, true}};
        };
        host.open_transport = [loop, client](const auto&, const auto&) -> std::shared_ptr<void> {
            *client = std::make_shared<McpClient>([loop](const auto& m, const auto& p) { return loop->exchange(m, p); });
            (void)(*client)->list_tools();
            return *client;
        };
        host.close_transport = [](const auto& resource) {
            auto c = std::static_pointer_cast<McpClient>(resource);
            c->close();
            return c->closed();
        };
        host.tool = [client](const auto& name, const auto&) {
            return std::make_shared<FuncTool>(name, "mcp tool", [client](const Json& j) {
                return (*client)->call_tool("read", j);
            });
        };
        auto doc = definition();
        doc["agent"]["governance"]["toolScope"]["mode"] = "none";
        auto r = assemble(doc.dump(), host);
        check(r.ok() && r.assembly->options().tools->specs().empty(), "MCP declared with empty scope assembles");
        bool scopeDenied = false;
        try { r.assembly->run("mcp-no-authority", "go"); }
        catch (const PraxoError& e) { scopeDenied = e.code() == "AGENT_TOOL_NOT_ALLOWED"; }
        check(scopeDenied && loop->calls == 0 && model->requests[0].tools.empty(),
              "MCP declaration grants zero tool authority without explicit scope");
        r.assembly->release();
        ++cases;
    }
    check(cases == 13, "lifecycle case count");
    std::cout << "configuration lifecycle=" << cases << " MCP framing=caller-supplied threaded NDJSON/HTTP loopback (no sockets)\n";
}
}
