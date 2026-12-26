module praxo.contract04.meta;

import std.digest : toHexString, LetterCase;
import std.digest.sha : sha256Of;
import std.string : toLower;

immutable string CONTRACT04_SPEC_VERSION = "0.4.0";
immutable string CONTRACT04_SDK_VERSION = "0.21.0";
immutable string CONTRACT04_LEGACY_SPEC_VERSION = "0.3.0";
immutable string CONTRACT04_API_VERSION = "praxo.config/v1";

string sha256HexBytes(const(ubyte)[] bytes) {
    auto digest = sha256Of(bytes);
    return toHexString!(LetterCase.lower)(digest[]).idup;
}

string sha256HexText(string text) {
    return sha256HexBytes(cast(const(ubyte)[]) text);
}
