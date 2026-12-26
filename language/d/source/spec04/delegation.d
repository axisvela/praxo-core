module spec04.delegation;

import std.algorithm : canFind;
import std.conv : to;
import std.stdio : writeln;

import praxo.candidate : Options, Runner;
import praxo.errors : PraxoError;
import praxo.json : JSONType, JSONValue, equals, get, getArray, getBool, getInt,
    getString, hasKey, parse, stringify;
import praxo.models : Action, Decision, Message, Session;
import praxo.contract04.config_types : Contract04Policy;
import praxo.contract04.delegation : Contract04Delegation;
import praxo.contract04.delegation_types : Contract04Parent, Contract04Reservation;
import praxo.contract04.json_strict : mergeJsonObject;

import spec04.support;

void delegationSuite() {
    auto fixture = delegationFixture();
    int traces = 0;
    int steps = 0;
    foreach (item; getArray(fixture, "cases")) {
        auto root = copy04(get(fixture, "root"));
        if (hasKey(item, "root")) mergeJsonObject(root, get(item, "root"));
        auto manager = new Contract04Delegation(get(root, "maxDepth"), get(root, "limits"),
            getStrArray(root, "tools"), getStrArray(root, "delegable"),
            getStrArray(root, "ceiling"), null, null,
            getStrArray(root, "deniedTools"), getBool(root, "policyError", false));
        Contract04Parent[string] nodes;
        Contract04Reservation[string] reservations;
        nodes["root"] = manager.root;
        foreach (rawStep; getArray(item, "steps")) {
            auto step = rawStep;
            auto id = optString(step, "id");
            auto reservationId = optString(step, "reservation");
            auto op = getString(step, "op");
            string outcome;
            switch (op) {
                case "launch": {
                    auto parentId = getString(step, "parent");
                    auto parentNode = parentId in nodes ? nodes[parentId] : null;
                    auto result = manager.admit(parentNode, getStrArray(step, "tools"),
                        id, getStrArray(step, "deniedTools"), null, step);
                    outcome = result.outcome;
                    if (result.parent !is null && id !is null) nodes[id] = result.parent;
                    break;
                }
                case "reserve": {
                    string toolName = optString(step, "tool");
                    auto node = id in nodes ? nodes[id] : null;
                    auto result = manager.reserve(node, getString(step, "unit"),
                        reservationId, toolName);
                    outcome = result.outcome;
                    if (result.reservation !is null && reservationId !is null) {
                        reservations[reservationId] = result.reservation;
                    }
                    break;
                }
                case "dispatch": {
                    auto reservation = reservationId in reservations ? reservations[reservationId] : null;
                    outcome = manager.dispatch(reservation);
                    break;
                }
                case "release": {
                    auto reservation = reservationId in reservations ? reservations[reservationId] : null;
                    outcome = manager.release(reservation);
                    break;
                }
                case "cancel": {
                    auto node = id in nodes ? nodes[id] : null;
                    outcome = manager.cancel(node);
                    break;
                }
                case "call": {
                    string toolName = optString(step, "tool");
                    auto node = id in nodes ? nodes[id] : null;
                    outcome = manager.call(node, getString(step, "unit"), toolName);
                    break;
                }
                default:
                    throw new Exception("unknown native trace operation: " ~ op);
            }
            check04(outcome == getString(step, "expect"),
                getString(item, "id") ~ " step " ~ to!string(steps) ~
                " op=" ~ op ~ " got=" ~ outcome ~ " want=" ~ getString(step, "expect"));
            steps++;
        }
        auto expect = get(item, "expect");
        auto consumed = manager.consumed;
        JSONValue[string] consumedJson;
        foreach (unit; ["childRuns", "modelCalls", "toolCalls"]) {
            consumedJson[unit] = JSONValue(consumed[unit]);
        }
        JSONValue[string] actualMap;
        actualMap["effects"] = JSONValue(manager.effects);
        actualMap["consumed"] = JSONValue(consumedJson);
        equal04(JSONValue(actualMap), expect, getString(item, "id") ~ " totals");
        traces++;
    }
    check04(traces == 17, "17 native delegation traces");
    writeln("SPEC04 delegation traces=", traces, " steps=", steps, " passed");

    // Input/reservation edge tests
    int checks = 0;
    JSONValue[] invalidLimits = [
        parse("{}"),
        parse(`{"childRuns":1,"modelCalls":1}`),
        parse(`{"childRuns":true,"modelCalls":1,"toolCalls":1}`),
        parse(`{"childRuns":1.0,"modelCalls":1,"toolCalls":1}`),
        parse(`{"childRuns":-1,"modelCalls":1,"toolCalls":1}`),
        parse(`{"childRuns":2147483648,"modelCalls":1,"toolCalls":1}`),
        parse(`{"childRuns":1,"modelCalls":1,"toolCalls":1,"other":1}`)
    ];
    foreach (limits; invalidLimits) {
        bool rejected = false;
        try {
            new Contract04Delegation(JSONValue(1L), limits, [], [], []);
        } catch (PraxoError error) {
            rejected = error.code == "AGENT_INVALID_OPTIONS";
        } catch (Exception) {
        }
        check04(rejected, "invalid explicit root limits " ~ stringify(limits));
        checks++;
    }
    JSONValue[] invalidDepths = [JSONValue(null), JSONValue(true), JSONValue(0.5),
        JSONValue(-1L), JSONValue(2147483648L)];
    foreach (depth; invalidDepths) {
        bool rejected = false;
        try {
            new Contract04Delegation(depth, parse(`{"childRuns":0,"modelCalls":0,"toolCalls":0}`),
                [], [], []);
        } catch (PraxoError error) {
            rejected = error.code == "AGENT_INVALID_OPTIONS";
        } catch (Exception) {
        }
        check04(rejected, "invalid depth " ~ stringify(depth));
        checks++;
    }
    auto manager = new Contract04Delegation(JSONValue(1L),
        parse(`{"childRuns":1,"modelCalls":1,"toolCalls":1}`),
        ["read"], ["read"], ["read"]);
    auto first = manager.reserve(manager.root, "modelCalls", "once");
    check04(manager.release(first.reservation) == "released", "release reservation");
    checks++;
    check04(manager.reserve(manager.root, "modelCalls", "once").outcome ==
        "reservation-denied", "released identity cannot be reused");
    checks++;
    check04(manager.dispatch(first.reservation) == "reservation-denied",
        "released handle cannot dispatch");
    checks++;
    auto foreign = new Contract04Delegation(JSONValue(1L),
        parse(`{"childRuns":1,"modelCalls":1,"toolCalls":1}`), [], [], []);
    check04(manager.admit(foreign.root, []).outcome == "parent-denied",
        "foreign parent handle denied");
    checks++;
    auto arguments = parse(`{"value":"original"}`);
    Contract04Policy[] snapshotPolicies = [(Action action) {
        return Decision(action.arguments.type == JSONType.object &&
            getString(action.arguments, "value") == "original", "denied");
    }];
    auto snapshots = new Contract04Delegation(JSONValue(1L),
        parse(`{"childRuns":1,"modelCalls":1,"toolCalls":1}`),
        ["read"], ["read"], ["read"], null, snapshotPolicies);
    auto reserved = snapshots.reserve(snapshots.root, "toolCalls", "snapshot", "read",
        Action("tool.invoke", "snapshot", "read", arguments), true);
    arguments.object["value"] = JSONValue("changed");
    check04(reserved.outcome == "reserved" &&
        snapshots.dispatch(reserved.reservation) == "dispatched",
        "reservation owns private argument snapshot");
    checks++;
    writeln("SPEC04 delegation root/reservation edges=", checks, " passed");
}
