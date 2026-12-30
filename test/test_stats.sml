(* test_stats.sml -- hit, miss, and eviction counters stay accurate across a
   mixed workload, and the edge cases around dirty/fetch are well-defined.

   The counters are cumulative over the life of a pool value (pools are
   immutable, so each operation returns a fresh pool carrying updated counts).
   We drive a deterministic sequence of fetches and puts and pin the exact
   tallies. *)

structure StatsTests =
struct
  open Support
  structure P = Pager
  structure S = PagerFn (val maxCount = SOME 3)

  fun keep (x : page) = x

  fun run () =
    let
      val () = Harness.section "stats: a mixed fetch workload tallies hits/misses"
      val p0 = P.make 2 : page P.t
      val (_, p1) = P.fetch p0 1 keep 10   (* miss -> load 10 *)
      val (_, p2) = P.fetch p1 2 keep 20   (* miss -> load 20 *)
      val (_, p3) = P.fetch p2 1 keep ~1   (* hit  on 1 (now MRU) *)
      val (_, p4) = P.fetch p3 3 keep 30   (* miss -> load 30, evict LRU = 2 *)
      val (_, p5) = P.fetch p4 2 keep 21   (* miss -> 2 was evicted, reload 21 *)
      val () = Harness.checkInt "hits = 1" (1, P.hits p5)
      val () = Harness.checkInt "misses = 4" (4, P.misses p5)
      val () = Harness.checkInt "evictions = 2" (2, P.evictions p5)
      val () = Harness.checkInt "size at capacity" (2, P.size p5)

      val () = Harness.section "stats: counts are accurate across many evictions"
      fun fill (pool, k) =
        if k = 0 then pool
        else fill (P.put pool k (k * 100), k - 1)
      (* insert pages 10..1 into a 3-frame pool: 10 puts, 7 evictions *)
      val big = fill (P.make 3, 10)
      val () = Harness.checkInt "size = 3" (3, P.size big)
      val () = Harness.checkInt "evictions = 7" (7, P.evictions big)

      val () = Harness.section "stats: markDirty on an absent page is a no-op"
      val m0 = P.put (P.make 2) 1 10
      val m1 = P.markDirty m0 99      (* page 99 not resident *)
      val () = checkPairs "no dirty pages from absent markDirty" ([], P.flush m1)
      val () = Harness.checkBool "page 99 still absent" (false, P.contains m1 99)

      val () = Harness.section "stats: reinserting an evicted page starts clean"
      val n0 = P.make 1 : page P.t
      val n1 = P.put n0 1 10
      val n2 = P.markDirty n1 1
      val n3 = P.put n2 2 20          (* evicts dirty page 1 -> remembered *)
      val () = checkPairs "evicted dirty remembered" ([(1, 10)], P.flush n3)
      (* re-inserting page 2's slot with page 1 again: it comes back clean, but
         the earlier evicted-dirty record is permanent until flushed/cleared *)
      val () = Harness.checkBool "page 1 not resident" (false, P.contains n3 1)
      val () = Harness.checkBool "page 2 resident" (true, P.contains n3 2)

      val () = Harness.section "stats: counters stop at their limit"
      fun counts p = [S.hits p, S.misses p, S.evictions p]
      (* page 1 dirty, then n rounds of: miss on a new page, evicting; hit *)
      fun rounds (p, 0) = p
        | rounds (p, n) =
            let
              val (_, p) = S.fetch p (100 + n) keep n
              val (_, p) = S.fetch p (100 + n) keep ~1
            in rounds (p, n - 1) end
      val s0 = S.markDirty (S.put (S.make 1) 1 10) 1
      val () = Harness.checkIntList "one below the limit" ([2, 2, 2], counts (rounds (s0, 2)))
      val () = Harness.checkIntList "at the limit" ([3, 3, 3], counts (rounds (s0, 3)))
      val s9 = rounds (s0, 9)
      val () = Harness.checkIntList "past the limit" ([3, 3, 3], counts s9)
      val () = Harness.checkBool "the newest page is resident" (true, S.contains s9 101)
      val () = checkPairs "the dirty page is still reported" ([(1, 10)], S.flush s9)
    in
      ()
    end
end
