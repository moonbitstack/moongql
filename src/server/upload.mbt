///|
/// A file uploaded via the GraphQL Multipart Request specification.
pub(all) struct Upload {
  filename : String
  mime_type : String
  content : Bytes
}

///|
/// Parsed result of a GraphQL Multipart Request.
pub(all) struct MultipartRequest {
  operations : Json
  map : Map[String, Array[String]]
  files : Map[String, Upload]
}

///|
/// Errors raised when parsing a GraphQL Multipart Request.
#derive(Eq)
pub(all) suberror UploadError {
  InvalidMultipart(String)
  LimitExceeded(String)
}

///|
/// Parse a GraphQL Multipart Request payload (`operations`, `map`, and file
/// slots) while enforcing `max_file_bytes` and `max_total_bytes` limits.
pub fn parse_upload_request(
  operations_json : String,
  map_json : String,
  files : Map[String, Upload],
  max_file_bytes~ : Int32 = 10 * 1024 * 1024,
  max_total_bytes~ : Int32 = 32 * 1024 * 1024,
) -> MultipartRequest raise UploadError {
  let ops = @moonjson.loads(operations_json, flavor=@moonjson.strict) catch {
    e => raise InvalidMultipart("invalid operations JSON: \{e.message()}")
  }
  let raw_map = @moonjson.loads(map_json, flavor=@moonjson.strict) catch {
    e => raise InvalidMultipart("invalid map JSON: \{e.message()}")
  }
  let parsed_map : Map[String, Array[String]] = Map([])
  match raw_map {
    Object(entries) =>
      for slot, target in entries {
        match target {
          Array(paths) => {
            let arr : Array[String] = []
            for p in paths {
              match p {
                String(s) => arr.push(s)
                _ =>
                  raise InvalidMultipart(
                    "map path for '\{slot}' must be a string",
                  )
              }
            }
            parsed_map[slot] = arr
          }
          _ =>
            raise InvalidMultipart("map entry for '\{slot}' must be an array")
        }
      }
    _ => raise InvalidMultipart("map must be a JSON object")
  }
  let mut total = 0
  for name, up in files {
    let sz = up.content.length()
    if sz > max_file_bytes {
      raise LimitExceeded(
        "upload '\{name}' size \{sz} exceeds max_file_bytes \{max_file_bytes}",
      )
    }
    total = total + sz
    if total > max_total_bytes {
      raise LimitExceeded(
        "total upload size \{total} exceeds max_total_bytes \{max_total_bytes}",
      )
    }
  }
  { operations: ops, map: parsed_map, files, }
}
