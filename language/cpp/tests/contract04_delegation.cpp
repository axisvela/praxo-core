#include "contract04_support.hpp"
#include <map>

namespace s04 {
void delegation() {
    auto f = fixture("delegation.json");
    int count = 0, steps = 0;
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
                auto r = manager.reserve(nodes[text(step,"id")], text(step,"unit"), text(step,"tool"),
                                         Json::object(), text(step,"reservation"));
                outcome = r.outcome;
                if (op == "call" && r.ok()) outcome = manager.dispatch(r.call);
                else if (r.ok()) reservations[text(step,"reservation")] = r.call;
            } else if (op == "dispatch") outcome = manager.dispatch(reservations[text(step,"reservation")]);
            else if (op == "release") outcome = manager.release(reservations[text(step,"reservation")]);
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
    std::cout << "delegation traces=" << count << " steps=" << steps << " invalid limits=" << negatives+1 << '\n';
}
}
