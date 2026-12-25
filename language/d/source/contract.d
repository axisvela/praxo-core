module contract;

import praxo.json : parse;
import std.algorithm : sort;
import std.file : exists, readText;
import std.string : indexOf, strip;

immutable string praxoSpecVersion = "0.4.0";
immutable string praxoSdkVersion = "0.21.0";

string contractVectors(string root = ".") {
    if (root == "." && !exists("./spec/contract-versions.json")) {
        root = exists("../spec/contract-versions.json") ? ".." : "../..";
    }
    auto spec = root ~ "/spec";
    auto catalog = parse(readText(spec ~ "/contract-versions.json"));
    if (catalog["schema"].integer != 1) {
        throw new Exception("unsupported contract catalog schema");
    }
    auto versions = catalog["versions"];
    auto active = strip(readText(spec ~ "/SPEC_VERSION"));
    string[] selected;
    foreach (key, value; versions.object) {
        if (value["status"].str == "active") selected ~= key;
    }
    selected.sort();
    if (selected.length != 1 || selected[0] != active) {
        throw new Exception("contract catalog does not match SPEC_VERSION");
    }
    auto entry = versions[praxoSpecVersion];
    auto status = entry["status"].str;
    if (status != "active" && status != "supported") {
        throw new Exception("SDK contract is not active or supported");
    }
    auto directory = entry["vectors"].str;
    if (directory.length == 0 || directory[0] == '/' || directory[0] == '\\' ||
            indexOf(directory, "..") >= 0) {
        throw new Exception("invalid contract vector directory");
    }
    auto vectors = spec ~ "/" ~ directory;
    if (!exists(vectors ~ "/toolcall.json")) {
        throw new Exception("invalid contract vector directory");
    }
    return vectors;
}
