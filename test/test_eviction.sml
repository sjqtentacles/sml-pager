(* test_eviction.sml -- the page-replacement policy is least-recently-used,
   inherited from the vendored sml-lru.

   Two properties matter for a buffer pool:
     1. Filling past capacity evicts the least-recently-used page.
     2. Touching a page (via `fetch`) refreshes its recency, protecting it from
        the next eviction even though it was inserted earliest. *)

structure EvictionTests =
struct
  open Support
  structure P = Pager

  (* A loader that ignores its default and is never expected to fire on a hit;
     for misses we just install the supplied default. *)
  fun keep (x : page) = x

  fun run () =
    let
      val () = Harness.section "eviction: filling past capacity drops the LRU page"
      val p0 = P.make 3 : page P.t
      val p1 = P.put p0 1 10
      val p2 = P.put p1 2 20
      val p3 = P.put p2 3 30
      (* insert 4 -> page 1 (least recently used) is evicted *)
      val p4 = P.put p3 4 40
      val () = Harness.checkBool "page 1 evicted" (false, P.contains p4 1)
      val () = Harness.checkBool "page 2 retained" (true, P.contains p4 2)
      val () = Harness.checkBool "page 3 retained" (true, P.contains p4 3)
      val () = Harness.checkBool "page 4 inserted" (true, P.contains p4 4)
      val () = Harness.checkInt "evictions = 1" (1, P.evictions p4)

      val () = Harness.section "eviction: a re-accessed page is protected"
      val q0 = P.make 3 : page P.t
      val q1 = P.put q0 1 10
      val q2 = P.put q1 2 20
      val q3 = P.put q2 3 30
      (* touch page 1 so it is most-recently used; now page 2 is the LRU. *)
      val (v1, q4) = P.fetch q3 1 keep ~1
      val () = Harness.checkInt "fetch hit returns cached value" (10, v1)
      val () = Harness.checkInt "hit recorded" (1, P.hits q4)
      val () = Harness.checkInt "no miss on hit" (0, P.misses q4)
      val q5 = P.put q4 4 40
      val () = Harness.checkBool "page 1 protected (still resident)" (true, P.contains q5 1)
      val () = Harness.checkBool "page 2 evicted instead" (false, P.contains q5 2)
      val () = Harness.checkBool "page 3 retained" (true, P.contains q5 3)
      val () = Harness.checkBool "page 4 inserted" (true, P.contains q5 4)

      val () = Harness.section "eviction: fetch miss loads via loader/default"
      val r0 = P.make 2 : page P.t
      (* miss on page 7: loader doubles the default 21 -> 42 installed *)
      val (v7, r1) = P.fetch r0 7 (fn d => d * 2) 21
      val () = Harness.checkInt "miss loads loader(default)" (42, v7)
      val () = Harness.checkBool "loaded page now resident" (true, P.contains r1 7)
      val () = Harness.checkInt "miss recorded" (1, P.misses r1)
      val () = Harness.checkInt "no hit on miss" (0, P.hits r1)
      (* a second fetch of the same page is a hit returning the loaded value *)
      val (v7b, r2) = P.fetch r1 7 keep ~1
      val () = Harness.checkInt "re-fetch is a hit with same value" (42, v7b)
      val () = Harness.checkInt "hits = 1 after re-fetch" (1, P.hits r2)
    in
      ()
    end
end
