import ../errors

const
  httpResponseLimit* = 16 * 1024 * 1024
  httpStreamLimit* = 64 * 1024 * 1024
  httpErrorDetailLimit* = 512

proc boundedDetail*(body: string, limit: int = httpErrorDetailLimit): string =
  if body.len > limit:
    return body[0 ..< limit]
  return body

proc requireResponseBudget*(body: string, limit: int, code: string,
                            message: string = "response body exceeds size limit") =
  if body.len > limit:
    raisePraxo(code, message)
