(* test_dirty.sml -- dirty-page tracking and write-back reporting.

   A page becomes dirty when `markDirty` is called on a resident page. The
   pager must report dirty pages for write-back in two situations, always in a
   deterministic order (ascending pageid):
     - on demand, via `flush`, for every page still resident and dirty;
     - automatically, when a dirty page is evicted to make room -- the evicted
       dirty page is remembered so `flush` still surfaces it.

   `flush` returns the union of evicted-while-dirty pages and currently
   resident dirty pages, sorted ascending by pageid. Clean pages are never
   reported. *)

structure DirtyTests =
struct
  open Support
  structure P = Pager

  fun run () =
    let
      val () = Harness.section "dirty: only marked pages are flushed"
      val p0 = P.make 4 : page P.t
      val p1 = P.put p0 1 10
      val p2 = P.put p1 2 20
      val p3 = P.put p2 3 30
      (* mark pages 3 and 1 dirty (out of order) -- flush must sort ascending *)
      val p4 = P.markDirty p3 3
      val p5 = P.markDirty p4 1
      val () = checkPairs "flush reports dirty pages ascending"
                 ([(1, 10), (3, 30)], P.flush p5)
      val () = Harness.checkBool "page 1 dirty" (true, P.isDirty p5 1)
      val () = Harness.checkBool "page 2 clean" (false, P.isDirty p5 2)

      val () = Harness.section "dirty: overwriting a clean page keeps it clean"
      val c0 = P.put (P.make 2) 5 50
      val () = checkPairs "no dirty pages initially" ([], P.flush c0)

      val () = Harness.section "dirty: a dirty page evicted is still reported"
      val d0 = P.make 2 : page P.t
      val d1 = P.put d0 1 10
      val d2 = P.put d1 2 20
      val d3 = P.markDirty d2 1   (* page 1 dirty, and it is the LRU *)
      (* inserting page 3 evicts page 1 (LRU); its dirty contents are kept *)
      val d4 = P.put d3 3 30
      val () = Harness.checkBool "page 1 evicted" (false, P.contains d4 1)
      val () = Harness.checkInt "one eviction" (1, P.evictions d4)
      val () = checkPairs "evicted dirty page surfaced by flush"
                 ([(1, 10)], P.flush d4)

      val () = Harness.section "dirty: evicted-dirty + resident-dirty merge, ascending"
      val e0 = P.make 2 : page P.t
      val e1 = P.put e0 4 40
      val e2 = P.put e1 2 20
      val e3 = P.markDirty e2 4   (* page 4 dirty, LRU *)
      val e4 = P.put e3 6 60      (* evicts page 4 (dirty) *)
      val e5 = P.markDirty e4 2   (* page 2 now dirty and resident *)
      (* evicted dirty: (4,40); resident dirty: (2,20) -> ascending [(2,20),(4,40)] *)
      val () = checkPairs "merged dirty report ascending by pageid"
                 ([(2, 20), (4, 40)], P.flush e5)

      val () = Harness.section "dirty: a clean page evicted is NOT reported"
      val f0 = P.make 2 : page P.t
      val f1 = P.put f0 1 10      (* clean *)
      val f2 = P.put f1 2 20
      val f3 = P.put f2 3 30      (* evicts clean page 1 *)
      val () = Harness.checkBool "page 1 evicted" (false, P.contains f3 1)
      val () = checkPairs "clean eviction produces no flush entry" ([], P.flush f3)

      (* page 1 evicted while dirty, page 2 resident and clean *)
      fun evicted v = P.put (P.markDirty (P.put (P.make 1) 1 v) 1) 2 20 : page P.t

      val () = Harness.section "dirty: fetching a page that awaits write-back"
      val (v, g1) = P.fetch (evicted 11) 1 (fn d => d) 10
      val () = Harness.checkInt "newest contents, not the disk copy" (11, v)
      val () = Harness.checkBool "still dirty" (true, P.isDirty g1 1)
      val () = Harness.checkInt "counted as a miss" (1, P.misses g1)
      val () = Harness.checkInt "not counted as a hit" (0, P.hits g1)
      val () = checkPairs "reported once" ([(1, 11)], P.flush g1)
      val (v3, g2) = P.fetch g1 3 (fn d => d) 30
      val () = Harness.checkInt "another page still loads its default" (30, v3)
      val () = checkPairs "evicted again, still reported once" ([(1, 11)], P.flush g2)

      val () = Harness.section "dirty: one flush entry per page, newest contents"
      val h1 = P.markDirty (P.put (evicted 10) 1 11) 1
      val () = checkPairs "resident copy supersedes the evicted one"
                 ([(1, 11)], P.flush h1)
      val h2 = P.put h1 2 21
      val () = checkPairs "second eviction supersedes the first"
                 ([(1, 11)], P.flush h2)
      val i1 = P.put (evicted 10) 1 11
      val () = checkPairs "put over a pending version takes over its write"
                 ([(1, 11)], P.flush i1)
      val () = Harness.checkBool "and is dirty" (true, P.isDirty i1 1)
      val (v1, _) = P.fetch (P.put i1 3 30) 1 (fn d => d) 9
      val () = Harness.checkInt "also after its own eviction" (11, v1)

      val () = Harness.section "dirty: drain acknowledges the write-back"
      val (ws, k1) = P.drain e5
      val () = checkPairs "drain lists what flush lists" (P.flush e5, ws)
      val () = checkPairs "nothing awaits write-back afterwards" ([], P.flush k1)
      val () = Harness.checkBool "resident page is clean" (false, P.isDirty k1 2)
      val () = Harness.checkBool "and still resident" (true, P.contains k1 2)
      val () = Harness.checkInt "evictions unchanged" (P.evictions e5, P.evictions k1)
      val () = checkPairs "a page dirtied later is reported again"
                 ([(2, 20)], P.flush (P.markDirty k1 2))
      val (v4, _) = P.fetch k1 4 (fn d => d) 41
      val () = Harness.checkInt "a drained page is loaded from disk again" (41, v4)
    in
      ()
    end
end
