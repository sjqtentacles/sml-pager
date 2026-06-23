(* demo.sml

   A tour of `sml-pager`: drive a small fixed-capacity buffer pool over a
   handful of database pages on top of the vendored `sml-lru` eviction policy,
   then show how recency protects hot pages, how dirty pages are written back
   on eviction, and how the hit/miss/eviction counters add up. Page contents
   here are just ints (think "version numbers"); the output is byte-identical
   across MLton and Poly/ML (fixed formatting, deterministic ordering).

   Build and run with `make example`. *)

structure P = Pager

fun line s = print (s ^ "\n")

(* A page loader for fetch misses: pretend we read the page off "disk" and the
   on-disk contents of page p are p * 100. *)
fun loadFromDisk pid = pid * 100

fun showResident pool ids =
  let
    val present = List.filter (fn id => P.contains pool id) ids
    val txt = "[" ^ String.concatWith ", " (List.map Int.toString present) ^ "]"
  in
    line ("  resident frames: " ^ txt
          ^ "   (size " ^ Int.toString (P.size pool)
          ^ "/" ^ Int.toString (P.capacity pool) ^ ")")
  end

fun showStats pool =
  line ("  hits " ^ Int.toString (P.hits pool)
        ^ "   misses " ^ Int.toString (P.misses pool)
        ^ "   evictions " ^ Int.toString (P.evictions pool))

fun showFlush pool =
  let
    val dirty = P.flush pool
    val txt =
      "[" ^ String.concatWith ", "
              (List.map (fn (k, v) => Int.toString k ^ "=" ^ Int.toString v) dirty)
      ^ "]"
  in
    line ("  write-back queue (dirty, ascending pageid): " ^ txt)
  end

val () = line "=== sml-pager demo ============================================"
val () = line ""
val () = line "A 3-frame buffer pool over database pages, on top of sml-lru."
val () = line ""

(* Cold start: fetch pages 1, 2, 3 -- three misses, no evictions yet. *)
val pool = P.make 3
val (_, pool) = P.fetch pool 1 (fn d => d) (loadFromDisk 1)
val (_, pool) = P.fetch pool 2 (fn d => d) (loadFromDisk 2)
val (_, pool) = P.fetch pool 3 (fn d => d) (loadFromDisk 3)
val () = line "After cold-loading pages 1, 2, 3:"
val () = showResident pool [1, 2, 3, 4, 5]
val () = showStats pool
val () = line ""

(* Re-fetch page 1 (a hit) so it becomes the most-recently used; page 2 is now
   the least-recently used and the next eviction victim. *)
val (_, pool) = P.fetch pool 1 (fn d => d) ~1
val () = line "After re-fetching page 1 (a hit -> page 1 is now hot):"
val () = showStats pool
val () = line ""

(* Mark page 1 dirty (we modified it in memory). *)
val pool = P.markDirty pool 1
val () = line "Marked page 1 dirty."
val () = showFlush pool
val () = line ""

(* Fetch page 4 (a miss). The pool is full, so the LRU page (2) is evicted.
   Page 2 was clean, so nothing is queued for write-back. *)
val (_, pool) = P.fetch pool 4 (fn d => d) (loadFromDisk 4)
val () = line "After fetching page 4 (miss -> evicts clean LRU page 2):"
val () = showResident pool [1, 2, 3, 4, 5]
val () = showStats pool
val () = line ""

(* Make page 3 dirty too, then fetch page 5 (a miss). The LRU page is now 3,
   which is dirty, so it is queued for write-back as it is evicted. *)
val pool = P.markDirty pool 3
val (_, pool) = P.fetch pool 5 (fn d => d) (loadFromDisk 5)
val () = line "After dirtying page 3 then fetching page 5 (evicts dirty page 3):"
val () = showResident pool [1, 2, 3, 4, 5]
val () = showStats pool
val () = showFlush pool
val () = line ""

val () = line "==============================================================="
