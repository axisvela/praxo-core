#include "contract04_support.hpp"
#include <map>
#include <set>

namespace s04 {
void delegation() {
    auto f = fixture("delegation.json");
    int count = 0, steps = 0;
    std::set<std::string> ops_seen;
    for (const auto& c : f.at("cases").as_array()) {
        auto root = f.at("root");
        if (c.contains("root"))
            for (const auto& [k,v] : c.at("root").as_object()) root[k] = v;
        DelegationRootConfig config;
        check(delegation_limits_from_root(root, config.limits), "trace root limits");
        config.tools = list(root.at("tools"));
        config.delegable = list(root.at("delegable"));
        config.ceiling = list(root.at("ceiling"));
        config.denied_tools = list(root.at("deniedTools"));
        config.policy_error = root.at("policyError").is_bool() && root.at("policyError").as_bool();
        DelegationManager manager(config, 0);
        std::map<std::string, std::shared_ptr<DelegationHandle>> nodes{{"root",manager.root()}};
        std::map<std::string, std::shared_ptr<DelegationCall>> reservations;
        for (const auto& step : c.at("steps").as_array()) {
            auto op = text(step,"op");
            ops_seen.insert(op);
            std::string outcome;
            if (op == "launch") {
                auto request = step;
                request.as_object().erase("op");
                request.as_object().erase("expect");
                request.as_object().erase("parent");
                auto r = manager.launch_json(nodes[text(step,"parent")], request.dump());
                outcome = r.outcome;
                if (r.ok()) nodes[text(step,"id")] = r.handle;
            } else if (op == "cancel") outcome = manager.cancel(nodes[text(step,"id")]);
            else if (op == "reserve" || op == "call") {
                auto key = op == "call" ? "$trace-call-" + std::to_string(steps) : text(step,"reservation");
                auto r = manager.reserve(nodes[text(step,"id")], text(step,"unit"), text(step,"tool"),
                                         Json::object(), key);
                outcome = r.outcome;
                if (op == "call" && r.ok()) outcome = manager.dispatch(r.call);
                else if (r.ok()) reservations[text(step,"reservation")] = r.call;
            } else if (op == "dispatch") outcome = manager.dispatch(reservations[text(step,"reservation")]);
            else if (op == "release") outcome = manager.release(reservations[text(step,"reservation")]);
            else throw std::runtime_error("unknown delegation trace op: " + op);
            check(outcome == text(step,"expect"), text(c,"id") + " " + op + ": " + outcome);
            ++steps;
        }
        auto usage = manager.usage();
        Json observed = Json::object();
        observed["effects"] = static_cast<double>(usage.effects);
        observed["consumed"]["childRuns"] = static_cast<double>(usage.child_runs);
        observed["consumed"]["modelCalls"] = static_cast<double>(usage.model_calls);
        observed["consumed"]["toolCalls"] = static_cast<double>(usage.tool_calls);
        check(observed == c.at("expect"), text(c,"id") + " ledger " + observed.dump());
        ++count;
    }
    for (const char* op : {"launch", "cancel", "reserve", "dispatch", "release", "call"})
        check(ops_seen.count(op) == 1, std::string("delegation op replayed: ") + op);
    {
        DelegationRootConfig config;
        config.limits = {10, 10, 10, 3};
        config.tools = {"read"};
        config.delegable = {"read"};
        config.ceiling = {"read"};
        DelegationManager m1(config, 0), m2(config, 0);
        for (const auto& extra : {std::string("\"maxDepth\":9"), std::string("\"ledger\":{}"),
                                  std::string("\"policy\":{}"), std::string("\"max_depth\":0")}) {
            std::string payload = std::string("{\"tools\":[\"read\"],") + extra + "}";
            auto r = m1.launch_json(m1.root(), payload);
            check(r.outcome == (extra.find("max_depth") != std::string::npos ? "scope-denied" : "reset-denied"),
                  "forbidden launch field rejected: " + payload);
        }
        check(m1.launch(m2.root(), "go", {"read"}).outcome == "parent-denied", "foreign manager parent denied");
        check(m1.launch_json(m2.root(), "{\"tools\":[\"read\"]}").outcome == "parent-denied",
              "foreign manager JSON parent denied");
        check(!m1.owns(m2.root()) && m1.owns(m1.root()), "handle ownership identity");
        DelegationTaskInfo nullInfo;
        check(m1.cancel(nullptr) == "parent-denied" && m1.wait(nullptr, 10, nullInfo) == "parent-denied",
              "null parent handle denied");
        check(m1.usage().child_runs == 0 && m1.usage().effects == 0, "parent denials have zero budget effects");
    }
    check(delegation_wire_code("cancelled") == "AGENT_CANCELLED", "wire code cancelled");
    check(delegation_wire_code("scope-denied") == "AGENT_TOOL_NOT_ALLOWED", "wire code scope");
    check(delegation_wire_code("policy-denied") == "AGENT_POLICY_DENIED", "wire code policy");
    check(delegation_wire_code("policy-error") == "AGENT_POLICY_FAILED", "wire code policy error");
    check(delegation_wire_code("budget-denied") == "AGENT_INVALID_OPTIONS", "wire code budget");
    check(delegation_wire_code("depth-denied") == "AGENT_INVALID_OPTIONS", "wire code depth");
    DelegationLimits limits;
    int negatives = 0;
    for (const auto& v : {Json(nullptr), Json(true), Json(0.5), Json(-1), Json(2147483648.0)}) {
        auto r = f.at("root");
        r["limits"]["childRuns"] = v;
        check(!parse_delegation_limits(r.dump(), limits), "invalid budget rejected");
        ++negatives;
    }
    auto r = f.at("root");
    r["limits"].as_object().erase("toolCalls");
    check(!delegation_limits_from_root(r, limits), "missing budget rejected");
    check(count == 17, "delegation trace count");
    std::cout << "delegation traces=" << count << " steps=" << steps << " invalid limits=" << negatives+1
              << " boundary negatives=9\n";
}
}
