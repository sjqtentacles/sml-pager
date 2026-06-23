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
    in
      ()
    end
end
