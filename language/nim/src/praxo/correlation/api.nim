import std/json
import ../errors
import ./support
import ./types
import ./propagation
import ./mapping

export support, types, propagation, mapping

proc validateSnapshot*(snapshot: JsonNode, untrusted: bool = false): JsonNode =
  validateSnapshotNode(snapshot, untrusted)

proc validateRef*(refNode: JsonNode, expectedTypes: seq[string] = @[],
                  untrusted: bool = false): JsonNode =
  validateRefNode(refNode, expectedTypes, untrusted)

proc validateCausalLink*(link: JsonNode, untrusted: bool = false): JsonNode =
  validateLinkNode(link, untrusted)

proc correlationErrorCode*(error: ref CatchableError): string =
  return errors.errorCode(error)
