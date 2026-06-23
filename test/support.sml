(* support.sml -- shared helpers for the sml-pager tests.

   The pager maps pageid (int) -> page contents; the test suites use `int`
   contents throughout, so every comparison is exact (integer or structural
   equality). Unlike a numeric library there is no floating point here, so no
   epsilon machinery is needed -- the helpers below just render
   `(pageid, contents)` flush lists for readable failure messages. *)

structure Support =
struct
  structure P = Pager

  (* A concrete page-content type for the suites: a plain int. *)
  type page = int

  (* Render a flush result -- a list of (pageid, contents) pairs -- so a
     mismatch prints both sides. *)
  fun pairToString (k, v) = "(" ^ Int.toString k ^ "," ^ Int.toString v ^ ")"
  fun pairsToString xs = "[" ^ String.concatWith "," (List.map pairToString xs) ^ "]"

  fun checkPairs name (expected, actual) =
    if expected = actual then Harness.check name true
    else
      ( Harness.check name false
      ; print ("       expected " ^ pairsToString expected
               ^ " got " ^ pairsToString actual ^ "\n") )

  (* Sorted ascending list of the resident pageids, for asserting membership
     without depending on internal ordering. *)
  fun residentIds (pool : page P.t) ids =
    List.filter (fn id => P.contains pool id) ids
end
