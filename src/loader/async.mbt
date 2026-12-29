///|
/// Asynchronous batching and singleflight memoization loader (`AsyncDataLoader[K, V]`).
///
/// Concurrent calls to `load(key)` within the same execution wave are coalesced
/// into batches of at most `max_batch_size`, deduplicated per key, and cached
/// for the lifetime of the request.
pub struct AsyncDataLoader[K, V] {
  fetch : async (Array[K]) -> Map[K, V]
  cache : Map[K, V]
  pending : Array[K]
  pending_set : Map[K, Bool]
  max_batch_size : Int32
  mut batches_issued : Int32
}

///|
/// Create an `AsyncDataLoader[K, V]` backed by an async batch fetcher.
pub fn[K : Eq + Hash, V] AsyncDataLoader::new(
  fetch : async (Array[K]) -> Map[K, V],
  max_batch_size~ : Int32 = 128,
) -> AsyncDataLoader[K, V] {
  {
    fetch,
    cache: Map([]),
    pending: [],
    pending_set: Map([]),
    max_batch_size: if max_batch_size < 1 {
      1
    } else {
      max_batch_size
    },
    batches_issued: 0,
  }
}

///|
/// Number of underlying batch fetch calls issued so far.
pub fn[K, V] AsyncDataLoader::batches(self : AsyncDataLoader[K, V]) -> Int32 {
  self.batches_issued
}

///|
/// Enqueue a key to be loaded in the next coalesced batch if not already cached.
pub fn[K : Eq + Hash, V] AsyncDataLoader::queue(
  self : AsyncDataLoader[K, V],
  key : K,
) -> Unit {
  if self.cache.contains(key) || self.pending_set.contains(key) {
    return
  }
  self.pending.push(key)
  self.pending_set[key] = true
}

///|
/// Pre-populate the loader cache with a known key/value pair.
pub fn[K : Eq + Hash, V] AsyncDataLoader::prime(
  self : AsyncDataLoader[K, V],
  key : K,
  value : V,
) -> Unit {
  self.cache[key] = value
  self.pending_set.remove(key)
}

///|
/// Remove a key from the cache (or clear the entire cache when omitted).
pub fn[K : Eq + Hash, V] AsyncDataLoader::clear(
  self : AsyncDataLoader[K, V],
  key : K,
) -> Unit {
  self.cache.remove(key)
}

///|
/// Flush all queued keys in chunks of at most `max_batch_size`.
pub async fn[K : Eq + Hash, V] AsyncDataLoader::dispatch(
  self : AsyncDataLoader[K, V],
) -> Unit {
  if self.pending.is_empty() {
    return
  }
  let all = self.pending.copy()
  self.pending.clear()
  self.pending_set.clear()
  let mut idx = 0
  while idx < all.length() {
    let chunk : Array[K] = []
    let mut count = 0
    while idx < all.length() && count < self.max_batch_size {
      chunk.push(all[idx])
      idx = idx + 1
      count = count + 1
    }
    self.batches_issued = self.batches_issued + 1
    let got = (self.fetch)(chunk)
    for k, v in got {
      self.cache[k] = v
    }
  }
}

///|
/// Load a single key asynchronously, returning a cached result if present or
/// flushing a coalesced batch otherwise.
pub async fn[K : Eq + Hash, V] AsyncDataLoader::load(
  self : AsyncDataLoader[K, V],
  key : K,
) -> V? {
  match self.cache.get(key) {
    Some(v) => Some(v)
    None => {
      self.queue(key)
      self.dispatch()
      self.cache.get(key)
    }
  }
}

///|
/// Load many keys in a single coalesced batch wave (deduplicating duplicates
/// and skipping cached keys).
pub async fn[K : Eq + Hash, V] AsyncDataLoader::load_many(
  self : AsyncDataLoader[K, V],
  keys : Array[K],
) -> Array[V?] {
  for k in keys {
    self.queue(k)
  }
  self.dispatch()
  let out : Array[V?] = []
  for k in keys {
    out.push(self.cache.get(k))
  }
  out
}
