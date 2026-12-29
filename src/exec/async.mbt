// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Asynchronous execution: the same document, the same response, resolved with
/// resolvers that wait.
///
/// The traversal is written once here, beside the synchronous one, because the
/// two differ in something the language will not let one express for the other:
/// a synchronous function cannot call an asynchronous one, so the part of the
/// walk that calls resolvers cannot be shared. Everything the walk *decides* —
/// which fields a selection collects, how arguments coerce, what a leaf
/// serialises to, where an error goes, how a non-null value propagates — is the
/// same code the synchronous engine calls.
///
/// Sibling fields are independent (§6.2.2), so they are resolved concurrently
/// under `Limits.max_concurrency`; the root fields of a mutation are not
/// (§6.2.3), so they run one after another. Each field keeps its own error list
/// and its own deferrals, and the parent merges them in document order, so a
/// response does not depend on the order the tasks happened to finish in.

///|
/// The outcome of completing a value: either the completed value, or the news
/// that a non-null position came back null, which nulls the nearest enclosing
/// nullable position. This is the synchronous engine's `NullBubble` carried as a
/// value, because an asynchronous function that calls other asynchronous
/// functions cannot restrict itself to one error type.
priv enum Done {
  Value(Json)
  Bubbled
}

///|
/// What one field group produced: its value, the errors and deferrals found
/// underneath it, and whether it bubbled.
priv struct Outcome {
  value : Json
  errors : Array[@lang.GqlError]
  pending : Array[Pending]
  bubble : Bool
}

///|
/// Which of the two kinds of postponed work a `Pending` stands for. It decides
/// when the work runs: a deferred fragment is executed as soon as the payload
/// that announced it is assembled, while a streamed remainder waits for the next
/// payload, because its items are what that payload carries.
priv enum PendingKind {
  Fragment
  Items
}

///|
/// Work the incremental delivery postpones: a `@defer`red fragment or a `@stream`ed
/// remainder of a list. `id` is what a client uses to join a `pending` entry to
/// the `incremental` entry that fulfils it; `path` and `label` are repeated from
/// the document so a client can place the result without keeping the request.
priv struct Pending {
  // A cell rather than a value: a pending is numbered when its payload announces
  // it, which is after the work that created it has run.
  id : Array[String]
  path : Array[Json]
  label : String?
  kind : PendingKind
  run : async () -> PendingDone
}

///|
/// What a postponed piece of work produced: the parts of the entry that goes into
/// `incremental` (absent when a streamed remainder turned out to be empty), the
/// errors it ran into, and any deferrals it found in turn.
priv struct PendingDone {
  entry : Array[(String, Json)]?
  errors : Array[@lang.GqlError]
  pending : Array[Pending]
}

///|
/// Read the argument a directive was given, resolving a variable through the
/// coerced values: `@defer(if: $defer)` is a deferral or not depending on what
/// the request supplied, and so is `@stream(initialCount: $n)`.
fn directive_argument(
  value : @lang.Value,
  variables : Map[String, Json],
) -> Json? {
  match value {
    Variable(name) => variables.get(name)
    BooleanValue(b) => Some(Json(b))
    StringValue(s, _) => Some(Json(s))
    IntValue(text) => {
      let n : Int32 = @string.parse_int(text) catch { _ => 0 }
      Some(Json::number(n.to_double(), repr=text))
    }
    FloatValue(text) => {
      let n : Double = @string.parse_double(text) catch { _ => 0.0 }
      Some(Json::number(n))
    }
    _ => None
  }
}

///|
/// Read the `@defer` directive on a fragment: whether to defer, and the label to
/// report it under. A directive that is absent, or whose `if` is false — written
/// out or supplied as a variable — is not a deferral.
fn defer_of(
  directives : Array[@lang.Directive],
  variables : Map[String, Json],
) -> (Bool, String?)? {
  for d in directives {
    if d.name == "defer" {
      let mut on = true
      let mut label : String? = None
      for a in d.arguments {
        match (a.name, directive_argument(a.value, variables)) {
          ("if", Some(True)) => on = true
          ("if", Some(False)) => on = false
          ("label", Some(String(s))) => label = Some(s)
          _ => ()
        }
      }
      if !on {
        return None
      }
      return Some((true, label))
    }
  }
  None
}

///|
/// Read the `@stream` directive on a field: whether to stream, its label, and how
/// many items go with the initial payload. `None` when the field is not streamed.
fn stream_of(
  directives : Array[@lang.Directive],
  variables : Map[String, Json],
) -> (String?, Int32)? {
  for d in directives {
    if d.name == "stream" {
      let mut on = true
      let mut label : String? = None
      let mut initial = 0
      for a in d.arguments {
        match (a.name, directive_argument(a.value, variables)) {
          ("if", Some(True)) => on = true
          ("if", Some(False)) => on = false
          ("label", Some(String(s))) => label = Some(s)
          ("initialCount", Some(Number(n, ..))) => initial = n.to_int()
          _ => ()
        }
      }
      if !on {
        return None
      }
      return Some((label, initial))
    }
  }
  None
}

///|
/// CollectFields for the asynchronous engine: the same flattening as §6.3.2,
/// except that a `@defer`red fragment is not expanded into the current selection
/// but reported separately, with the label it carries.
fn Exec::collect_fields_deferred(
  self : Exec,
  obj : @schema.ObjectType,
  selections : Array[@lang.Selection],
  visited : Map[String, Bool],
  keys : Array[String],
  groups : Map[String, Array[@lang.QueryField]],
  deferred : Array[(String?, Array[@lang.Selection])],
  allow_defer : Bool,
) -> Unit {
  for sel in selections {
    match sel {
      FieldSel(f) =>
        if self.should_include(f.directives) {
          let key = match f.alias_ {
            Some(a) => a
            None => f.name
          }
          match groups.get(key) {
            Some(g) => g.push(f)
            None => {
              keys.push(key)
              groups[key] = [f]
            }
          }
        }
      FragmentSpreadSel(name, dirs, _) =>
        if self.should_include(dirs) {
          let here = if allow_defer {
            match defer_of(dirs, self.variables) {
              Some((true, label)) => Some(label)
              _ => None
            }
          } else {
            None
          }
          match here {
            Some(label) =>
              // A deferred spread whose type condition does not match the object
              // in hand selects nothing here, so there is nothing to postpone.
              match self.fragments.get(name) {
                Some(frag) =>
                  if self.fragment_applies(frag.type_condition, obj) {
                    deferred.push((label, frag.selection_set))
                  }
                None => ()
              }
            None =>
              if visited.get(name) is None {
                visited[name] = true
                match self.fragments.get(name) {
                  Some(frag) =>
                    if self.fragment_applies(frag.type_condition, obj) {
                      self.collect_fields_deferred(
                        obj,
                        frag.selection_set,
                        visited,
                        keys,
                        groups,
                        deferred,
                        allow_defer,
                      )
                    }
                  None => ()
                }
              }
          }
        }
      InlineFragmentSel(cond, dirs, sels, _) =>
        if self.should_include(dirs) {
          let here = if allow_defer {
            match defer_of(dirs, self.variables) {
              Some((true, label)) => Some(label)
              _ => None
            }
          } else {
            None
          }
          match here {
            Some(label) => {
              let applies = match cond {
                None => true
                Some(c) => self.fragment_applies(c, obj)
              }
              if applies {
                deferred.push((label, sels))
              }
            }
            None => {
              let applies = match cond {
                None => true
                Some(c) => self.fragment_applies(c, obj)
              }
              if applies {
                self.collect_fields_deferred(
                  obj, sels, visited, keys, groups, deferred, allow_defer,
                )
              }
            }
          }
        }
    }
  }
}
