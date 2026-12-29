(* pager.sml

   A fixed-capacity buffer pool layered on the vendored `sml-lru` cache. The
   LRU cache owns residency and recency (and therefore eviction order); the
   pager threads four extra pieces of bookkeeping through every operation:

     - dirty:    pageids of resident pages flagged for write-back;
     - flushed:  (pageid, contents) of pages that were dirty when evicted, so
                 their contents are not lost (write-back log). A resident page
                 never has an entry here: `insert` drops it, after `fetch` has
                 taken over its contents. So a page is listed at most once;
     - evictions/hits/misses: cumulative counters.

   `sml-lru` evicts silently, so we detect an eviction by diffing the resident
   key set before and after a `put`: a key present before and absent after
   (other than the key just written) was evicted. Its pre-eviction contents are
   read from the cache snapshot, and if it was dirty it is appended to
   `flushed`. Everything is a pure transformation of an immutable record. *)

(* `maxCount` is the largest value the statistics may reach, where they stop, or
   NONE for no limit. It is a parameter only so that the tests can use a small
   one. *)
functor PagerFn (val maxCount : int option) :> PAGER =
struct
  structure L = Lru

  type 'a t =
    {cache     : (int, 'a) L.cache,
     dirty     : int list,
     flushed   : (int * 'a) list,
     capacity  : int,
     evictions : int,
     hits      : int,
     misses    : int}

  fun bump n =
    case maxCount of
        SOME m => if n >= m then n else n + 1
      | NONE => n + 1

  fun mk (cache, dirty, flushed, capacity, evictions, hits, misses) : 'a t =
    {cache = cache, dirty = dirty, flushed = flushed, capacity = capacity,
     evictions = evictions, hits = hits, misses = misses}

  fun make capacity =
    if capacity < 1 then raise Size
    else
    mk (L.make {capacity = capacity, policy = L.LRU, eq = (fn (a, b) => a = b)},
        [], [], capacity, 0, 0, 0)

  fun contains (p : 'a t) pid =
    List.exists (fn (k, _) => k = pid) (L.toList (#cache p))

  fun size (p : 'a t) = L.size (#cache p)

  fun capacity (p : 'a t) = #capacity p
  fun evictions (p : 'a t) = #evictions p
  fun hits (p : 'a t) = #hits p
  fun misses (p : 'a t) = #misses p

  fun member x xs = List.exists (fn y => y = x) xs
  fun without x xs = List.filter (fn y => y <> x) xs

  fun lookup pairs k =
    case List.find (fn (k', _) => k' = k) pairs of
        SOME (_, v) => SOME v
      | NONE => NONE

  (* Insert page `pid` with `contents`, reconciling the LRU eviction (if any)
     with the dirty set, the write-back log, and the eviction counter. The
     inserted/overwritten page is left clean, unless an older version of it is
     in the log: it replaces that version and takes over its pending write, so
     it is left dirty. *)
  fun insert (p : 'a t) pid contents =
    let
      val {cache, dirty, flushed, capacity, evictions, hits, misses} = p
      val pre = L.toList cache
      val cache' = L.put cache pid contents
      val afterKeys = List.map (fn (k, _) => k) (L.toList cache')
      (* keys present before, gone after, and not the key we just wrote *)
      val evicted =
        List.filter
          (fn (k, _) => k <> pid andalso not (member k afterKeys))
          pre
      (* fold each evicted page into the counters / dirty set / flush log *)
      val (dirty', flushed', evictions') =
        List.foldl
          (fn ((k, v), (d, fl, n)) =>
             if member k d
             then (without k d, fl @ [(k, v)], bump n)
             else (d, fl, bump n))
          (dirty, List.filter (fn (k, _) => k <> pid) flushed, evictions)
          evicted
    in
      mk (cache',
          if isSome (lookup flushed pid) then pid :: dirty' else without pid dirty',
          flushed', capacity, evictions', hits, misses)
    end

  fun put p pid contents = insert p pid contents

  fun fetch (p : 'a t) pid load default =
    let
      val {cache, dirty, flushed, capacity, evictions, hits, misses} = p
      val (found, cache') = L.get cache pid
    in
      case found of
          SOME v =>
            (v, mk (cache', dirty, flushed, capacity, evictions,
                    bump hits, misses))
        | NONE =>
            let
              (* count the miss first, then insert (which may evict) *)
              val p' = mk (cache', dirty, flushed, capacity, evictions,
                           hits, bump misses)
            in
              case lookup flushed pid of
                  (* evicted while dirty and not written back yet: the logged
                     contents are newer than anything `load` can read *)
                  SOME v => (v, insert p' pid v)
                | NONE =>
                    let val v = load default
                    in (v, insert p' pid v) end
            end
    end

  fun markDirty (p : 'a t) pid =
    let
      val {cache, dirty, flushed, capacity, evictions, hits, misses} = p
    in
      if contains p pid andalso not (member pid dirty)
      then mk (cache, pid :: dirty, flushed, capacity, evictions, hits, misses)
      else p
    end

  fun isDirty (p : 'a t) pid = contains p pid andalso member pid (#dirty p)

  (* Insertion sort by ascending pageid; avoids ListMergeSort for portability. *)
  fun sortByKey pairs =
    let
      fun ins ((k, v), []) = [(k, v)]
        | ins ((k, v), (k', v') :: rest) =
            if k <= k' then (k, v) :: (k', v') :: rest
            else (k', v') :: ins ((k, v), rest)
    in
      List.foldr ins [] pairs
    end

  fun flush (p : 'a t) =
    let
      val {cache, dirty, flushed, ...} = p
      val pairs = L.toList cache
      (* resident pages still flagged dirty, with their current contents *)
      val resident =
        List.mapPartial
          (fn pid => case lookup pairs pid of
                         SOME v => SOME (pid, v)
                       | NONE => NONE)
          dirty
    in
      sortByKey (flushed @ resident)
    end

  fun drain (p : 'a t) =
    let
      val {cache, capacity, evictions, hits, misses, ...} = p
    in
      (flush p, mk (cache, [], [], capacity, evictions, hits, misses))
    end
end

structure Pager = PagerFn (val maxCount = Int.maxInt)
