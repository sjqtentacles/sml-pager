(* pager.sig

   A fixed-capacity buffer pool / page cache -- the storage-engine "page
   replacement" layer. It maps page ids (`int`) to in-memory page contents
   (`'a`) and is layered on top of the vendored `sml-lru` cache, which supplies
   the least-recently-used eviction policy. The pager adds the bookkeeping a
   buffer manager needs on top of a bare cache: dirty-page tracking,
   write-back reporting, and hit/miss/eviction statistics.

   Everything is pure. A pool is an immutable value; every operation that
   changes it (`put`, `fetch`, `markDirty`, `drain`) returns a new pool, and the
   statistics counters are carried inside that value. There is no FFI, no IO,
   no wall-clock, no ambient randomness, and no threads, so the same sequence
   of operations always produces the same pool, byte-identically under MLton
   and Poly/ML.

   Model:
     - Capacity is measured in frames; the pool never holds more than
       `capacity` resident pages. Inserting a new page when full evicts the
       least-recently-used resident page (delegated to `sml-lru`).
     - A page is clean when first inserted (`put`) or loaded on a `fetch` miss,
       unless an evicted version of it still awaits write-back.
       `markDirty` flags a resident page as needing write-back.
     - When a *dirty* page is evicted, its (pageid, contents) is remembered so
       it is not silently lost; `flush` surfaces it. Evicting a *clean* page
       reports nothing.
     - `flush` returns every page awaiting write-back -- the union of
       evicted-while-dirty pages and currently-resident dirty pages -- sorted
       ascending by pageid for a total, deterministic order.

   Determinism: recency and eviction order come from `sml-lru`, which is itself
   deterministic; `flush` imposes a total ascending-pageid order, never relying
   on hashing or insertion order. *)

signature PAGER =
sig
  (* A buffer pool whose pages carry contents of type 'a. *)
  type 'a t

  (* `make capacity` is an empty pool holding at most `capacity` frames.
     Raises `Size` if `capacity` is less than 1. *)
  val make : int -> 'a t

  (* `fetch pool pid load default` pins/accesses page `pid`.

       - Hit: `pid` is resident. Returns its current contents and a pool with
         `pid`'s recency refreshed (protecting it from the next eviction) and
         the hit counter incremented. `load` and `default` are ignored.
       - Miss: `pid` is absent. The page contents are produced by `load
         default` and inserted (possibly evicting the LRU page, dirty pages
         being remembered for write-back). Returns the loaded contents and a
         pool with the miss counter incremented.
       - Miss on a page that was evicted while dirty and is still awaiting
         write-back: the remembered contents are reinstalled, still dirty,
         and returned; `load default` would be stale and is not used. Counted
         as a miss.

     A loaded page is inserted clean. The `('a -> 'a)` loader lets callers
     post-process the default (e.g. decode a raw frame); pass the identity
     function to install `default` verbatim. *)
  val fetch : 'a t -> int -> ('a -> 'a) -> 'a -> 'a * 'a t

  (* `put pool pid contents` inserts or overwrites page `pid`. A new page may
     evict the least-recently-used resident page (its dirty contents remembered
     for write-back); overwriting a resident page replaces its contents,
     refreshes its recency, and leaves it clean. If `pid` was evicted while
     dirty and still awaits write-back, the new contents replace the remembered
     ones and the page is dirty, so that the pending write is not lost.
     Returns the updated pool. *)
  val put : 'a t -> int -> 'a -> 'a t

  (* `markDirty pool pid` flags resident page `pid` as needing write-back. If
     `pid` is not resident this is a no-op. *)
  val markDirty : 'a t -> int -> 'a t

  (* `isDirty pool pid` is true when `pid` is resident and marked dirty. *)
  val isDirty : 'a t -> int -> bool

  (* `flush pool` lists every page awaiting write-back: pages evicted while
     dirty together with pages still resident and dirty, as (pageid, contents)
     pairs sorted ascending by pageid, each page once with its newest
     contents. Clean pages are never included. The pool is unchanged; use
     `drain` to also acknowledge the write-back. *)
  val flush : 'a t -> (int * 'a) list

  (* `drain pool` is `flush pool` together with a pool in which none of those
     pages awaits write-back any more: resident ones stay resident but clean,
     evicted ones are forgotten. Continue with that pool once the pages have
     been written. Recency and statistics are unchanged. *)
  val drain : 'a t -> (int * 'a) list * 'a t

  (* `contains pool pid` is true when `pid` is currently resident. *)
  val contains : 'a t -> int -> bool

  (* Number of pages currently resident (never exceeds `capacity`). *)
  val size : 'a t -> int

  (* The pool's frame capacity, as supplied to `make`. *)
  val capacity : 'a t -> int

  (* Cumulative number of evictions performed over the pool's life. This and
     the two counts below stop at the largest `int` instead of overflowing. *)
  val evictions : 'a t -> int

  (* Cumulative number of `fetch` hits over the pool's life. *)
  val hits : 'a t -> int

  (* Cumulative number of `fetch` misses over the pool's life. *)
  val misses : 'a t -> int
end
