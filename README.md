# sml-pager

A fixed-capacity database-style **buffer pool / page cache manager** in pure
Standard ML — the storage-engine "page replacement" layer that maps page ids
(`int`) to in-memory page contents (`'a`), with least-recently-used eviction,
dirty-page tracking, write-back reporting, and hit/miss/eviction statistics —
built on top of [`sml-lru`](https://github.com/sjqtentacles/sml-lru) for the
underlying eviction policy. No FFI, no external dependencies at runtime, and
**deterministic**, byte-identically under both [MLton](http://mlton.org/) and
[Poly/ML](https://www.polyml.org/).

[![CI](https://github.com/sjqtentacles/sml-pager/actions/workflows/ci.yml/badge.svg)](https://github.com/sjqtentacles/sml-pager/actions/workflows/ci.yml)

## Status

- 79 assertions, green on MLton and Poly/ML.
- Basis-library + vendored `sml-lru` only; deterministic across compilers.
- Vendors `sml-lru` (Layout B) under
  `lib/github.com/sjqtentacles/sml-lru/`, so the repo builds standalone.

## Purity

No FFI, no IO inside the library, no wall-clock, no ambient randomness, and no
threads. A pool is an immutable value: `make`, `put`, `fetch`, `markDirty`, and
`drain` all return a new pool, and the statistics counters are carried inside it. The
same sequence of operations always produces the same pool — and the same
write-back order — across runs, machines, and compilers; the test suite and the
demo are byte-identical under MLton and Poly/ML. Eviction order is inherited
from the deterministic `sml-lru`, and `flush` imposes a total ascending-pageid
order, so there is no reliance on hashing or insertion order.

## Install

With [`smlpkg`](https://github.com/diku-dk/smlpkg):

```
smlpkg add github.com/sjqtentacles/sml-pager
smlpkg sync
```

Include the MLB from your own (it pulls in the vendored `sml-lru`):

```
local
  $(SML_LIB)/basis/basis.mlb
  lib/github.com/sjqtentacles/sml-pager/... (via smlpkg)
in
  ...
end
```

This brings `structure Pager` (and the vendored `Lru`) into scope.

## Quick start

```sml
(* a 3-frame buffer pool; page contents here are ints *)
val pool = Pager.make 3

(* fetch pulls a page in; on a miss the loader produces the contents from the
   supplied default. (pid * 100) here stands in for "read off disk". *)
val (v1, pool) = Pager.fetch pool 1 (fn d => d) 100   (* miss -> 100 *)
val (v2, pool) = Pager.fetch pool 2 (fn d => d) 200   (* miss -> 200 *)
val (v3, pool) = Pager.fetch pool 3 (fn d => d) 300   (* miss -> 300 *)

(* re-fetching page 1 is a hit and refreshes its recency (now page 2 is LRU) *)
val (_,  pool) = Pager.fetch pool 1 (fn d => d) ~1    (* hit  -> 100 *)

(* modify page 1 in memory, then mark it dirty for write-back *)
val pool = Pager.put pool 1 101
val pool = Pager.markDirty pool 1

(* fetching a 4th page evicts the LRU page (2, which was clean) *)
val (_, pool) = Pager.fetch pool 4 (fn d => d) 400

val hot   = Pager.contains pool 1                     (* true  -- protected *)
val gone  = Pager.contains pool 2                     (* false -- evicted   *)
val stats = (Pager.hits pool, Pager.misses pool, Pager.evictions pool)
                                                      (* (1, 4, 1)          *)
val wb    = Pager.flush pool                          (* [(1, 101)]         *)

(* write the pages out, then continue with the acknowledged pool *)
val (wb, pool) = Pager.drain pool                     (* the same list      *)
val none  = Pager.flush pool                          (* []                 *)
```

## API (`signature PAGER`)

```sml
type 'a t

val make      : int -> 'a t                            (* capacity in frames    *)
val fetch     : 'a t -> int -> ('a -> 'a) -> 'a -> 'a * 'a t
val put       : 'a t -> int -> 'a -> 'a t              (* insert/overwrite       *)
val markDirty : 'a t -> int -> 'a t                    (* flag for write-back    *)
val isDirty   : 'a t -> int -> bool
val flush     : 'a t -> (int * 'a) list                (* dirty pages, ascending *)
val drain     : 'a t -> (int * 'a) list * 'a t         (* flush and acknowledge  *)
val contains  : 'a t -> int -> bool
val size      : 'a t -> int
val capacity  : 'a t -> int
val evictions : 'a t -> int
val hits      : 'a t -> int
val misses    : 'a t -> int
```

### Conventions

- **Frames & eviction.** Capacity is measured in frames; the pool never holds
  more than `capacity` resident pages. Inserting a *new* page when full evicts
  the least-recently-used resident page, delegated to `sml-lru`. Overwriting a
  resident page does not consume a new frame. `make` raises `Size` for a
  capacity below 1.
- **`fetch pool pid load default`.** On a *hit* it returns the resident
  contents and refreshes the page's recency (protecting it from the next
  eviction), incrementing `hits`; `load`/`default` are ignored. On a *miss* it
  installs `load default` as the new (clean) page — possibly evicting — and
  increments `misses`. The `('a -> 'a)` loader lets callers post-process the
  default (e.g. decode a raw frame); pass the identity function to install
  `default` verbatim. If the missed page was evicted while dirty and is still
  awaiting write-back, its remembered contents are reinstalled (still dirty)
  instead of the stale `load default`.
- **Dirty tracking & write-back.** A page is clean when first `put` or loaded
  on a `fetch` miss, except that a `put` over an evicted version which still
  awaits write-back takes over that write and is dirty. `markDirty` flags a resident page (a no-op for an absent
  one). When a *dirty* page is evicted, its `(pageid, contents)` is remembered
  so it is not lost; a *clean* eviction reports nothing. `flush` returns the
  union of evicted-while-dirty pages and currently-resident dirty pages, sorted
  **ascending by pageid** for a total, deterministic write-back order, each page
  once with its newest contents. `flush` only looks; `drain` also returns a pool
  in which those pages are clean or forgotten, to continue with once they have
  been written.
- **Statistics.** `hits`, `misses`, and `evictions` are cumulative over the
  pool value's life (pools are immutable, so each operation returns a fresh
  pool carrying updated counts). They stop at the largest `int`.
- **Layering.** Residency and recency — and therefore eviction order — come
  entirely from the vendored `sml-lru` LRU cache (keyed on pageid). The pager
  adds the buffer-manager bookkeeping (dirty set, write-back log, counters) on
  top, detecting each silent LRU eviction by diffing the resident key set
  before and after an insert.

## Build & test

```
make test        # MLton
make test-poly   # Poly/ML
make all-tests   # both
make example     # build + run examples/demo.sml
make clean
```

Both compilers run the same strict-TDD suite (79 assertions):

- **capacity respected** — a full pool stays bounded; overwriting a resident
  page is not a new frame and causes no eviction;
- **LRU eviction** — filling past capacity evicts the least-recently-used page,
  and a page re-accessed via `fetch` is protected from the next eviction;
- **dirty write-back** — only `markDirty`-flagged pages are flushed; a dirty
  page evicted to make room is still surfaced by `flush`; evicted-dirty and
  resident-dirty pages merge in ascending-pageid order; clean evictions report
  nothing;
- **accurate counters** — `hits`, `misses`, and `evictions` are pinned across a
  mixed fetch/put workload (including many forced evictions).

## Vendoring

This library depends on
[`sml-lru`](https://github.com/sjqtentacles/sml-lru), whose sources are
vendored verbatim under `lib/github.com/sjqtentacles/sml-lru/` (`lru.sig`,
`lru.sml`, and a `sources.mlb`). `src/pager.mlb` references that `sources.mlb`
first, then `pager.sig`/`pager.sml`; the Poly/ML `use`-chain loads the vendored
signature and structure first, in dependency order. `sml.pkg` records the
dependency in its `require` block so `smlpkg sync` can refresh it.

## Example

`make example` drives a 3-frame buffer pool through a deterministic access
pattern (output is byte-identical under MLton and Poly/ML):

```
=== sml-pager demo ============================================

A 3-frame buffer pool over database pages, on top of sml-lru.

After cold-loading pages 1, 2, 3:
  resident frames: [1, 2, 3]   (size 3/3)
  hits 0   misses 3   evictions 0

After re-fetching page 1 (a hit -> page 1 is now hot):
  hits 1   misses 3   evictions 0

Marked page 1 dirty.
  write-back queue (dirty, ascending pageid): [1=100]

After fetching page 4 (miss -> evicts clean LRU page 2):
  resident frames: [1, 3, 4]   (size 3/3)
  hits 1   misses 4   evictions 1

After dirtying page 3 then fetching page 5 (evicts dirty page 3):
  resident frames: [1, 4, 5]   (size 3/3)
  hits 1   misses 5   evictions 2
  write-back queue (dirty, ascending pageid): [1=100, 3=300]

===============================================================
```

### Poly/ML note

CI builds Poly/ML 5.9.1 from source rather than using the Ubuntu package
(Poly/ML 5.7.1), whose X86 code generator crashes (`asGenReg raised while
compiling`) on some code. See `.github/workflows/ci.yml`.

## License

MIT — see [LICENSE](LICENSE).
