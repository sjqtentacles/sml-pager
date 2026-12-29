(* test_capacity.sml -- the buffer pool never holds more than `capacity`
   frames, and the basic put/contains/size/capacity bookkeeping is accurate.

   A pool is created with three frames; we insert pages and confirm the
   resident set is bounded and that `contains`/`size`/`capacity` agree. *)

structure CapacityTests =
struct
  open Support
  structure P = Pager

  fun run () =
    let
      val () = Harness.section "capacity: empty pool"
      val p0 = P.make 3 : page P.t
      val () = Harness.checkInt "capacity = 3" (3, P.capacity p0)
      val () = Harness.checkInt "size [] = 0" (0, P.size p0)
      val () = Harness.checkBool "contains 0 = false" (false, P.contains p0 0)

      val () = Harness.section "capacity: inserts grow size up to capacity"
      val p1 = P.put p0 10 100
      val p2 = P.put p1 20 200
      val p3 = P.put p2 30 300
      val () = Harness.checkInt "size after 3 puts = 3" (3, P.size p3)
      val () = Harness.checkBool "contains 10" (true, P.contains p3 10)
      val () = Harness.checkBool "contains 20" (true, P.contains p3 20)
      val () = Harness.checkBool "contains 30" (true, P.contains p3 30)
      val () = Harness.checkInt "no evictions yet" (0, P.evictions p3)

      val () = Harness.section "capacity: a 4th distinct page stays bounded"
      val p4 = P.put p3 40 400
      val () = Harness.checkInt "size stays at capacity (3)" (3, P.size p4)
      val () = Harness.checkBool "newest page resident" (true, P.contains p4 40)
      val () = Harness.checkInt "one eviction recorded" (1, P.evictions p4)

      val () = Harness.section "capacity: overwrite is not a new frame"
      val q0 = P.put (P.make 2) 1 11
      val q1 = P.put q0 1 12
      val () = Harness.checkInt "size after overwrite = 1" (1, P.size q1)
      val () = Harness.checkInt "overwrite causes no eviction" (0, P.evictions q1)

      val () = Harness.section "capacity: must be positive"
      fun raisesSize name n =
        Harness.check name ((ignore (P.make n : page P.t); false) handle Size => true)
      val () = raisesSize "make 0 raises Size" 0
      val () = raisesSize "make ~1 raises Size" ~1
      val () = Harness.checkInt "make 1 is fine" (1, P.capacity (P.make 1 : page P.t))
    in
      ()
    end
end
