///|
/// A proxy between the sandbox and the model may answer gzip even though core only decompresses
/// the responses it asked for itself, and the compressed body then parses as an empty reply.
test "http: the request asks for the identity encoding" {
  let headers = request_headers(obj([("Content-Type", jstrv("application/json"))]).stringify())
  let key = @http.CaseInsensitiveString("Accept-Encoding")
  assert_eq(headers.get(key), Some("identity"))
}

///|
/// A caller that picked an encoding keeps it; the pin is only a default.
test "http: a chosen encoding is kept" {
  let body = obj(
    [("Accept-Encoding", jstrv("gzip")), ("Content-Type", jstrv("application/json"))],
  )
  let headers = request_headers(body.stringify())
  let key = @http.CaseInsensitiveString("Accept-Encoding")
  assert_eq(headers.get(key), Some("gzip"))
}
