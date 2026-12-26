# Changelog

## ayoprismatic/module-loader 1.0.2

- Enabled strict checking and optimization level 2 across the loader, both embedded Actor
  scripts, the Lune harness and the benchmarks. Pinned Lune 0.11.1 for the offline suite.
- Adapted upstream 4.0.1's lazy PlayerScripts lookup and parallel error tracebacks.
  Serial client startup no longer needs PlayerScripts. The fork keeps its 3.0.4 lifecycle behavior.
- Reused module discovery snapshots and cached folder depths during tagged relocation.
  A single container without tags skips the deduplication pass.
- Added tests for early client startup, both packaged Actor scripts, throwing lifecycle
  lookups and nested relocation tags.

## ayoprismatic/module-loader 1.0.1

- Discovery across multiple containers avoids repeatedly copying the accumulated module list.
  Predicate calls and module ordering are unchanged.

## ayoprismatic/module-loader 1.0.0

Fork of `crusherfire/module-loader@3.0.4` (b427a3e). Same public API and attributes. Every fix has a test in
`test/spec.luau` (`lune run test/spec`). Actors, streaming and replication were not tested, and nothing ran in Studio.

### Fixed

- Modules that overlapping containers reach were initialized and started twice.
- A module that yields and returns a table which throws on `.Init` or `.Start` left the loader waiting for good.
- Relocated modules: names with dots, slashes or percent signs, and two modules with the same path or name. Their pointers
  resolved to the wrong module or to none. A colliding module gets a folder of its own.
- Clients apply changed attributes and removed entries of a new relocation manifest, and keep the last one if the new one
  can't be read.
- `WaitForLoadedClient` waited for good for players who had left, and took any change of the attribute for "loaded".
- A `LoaderPriority` that isn't a number warns and counts as 0. It stopped the loader.
- `ServerLoaded` and its timestamp are cleared with the other state from the place file.

### Faster (medians of offline Lune runs against 3.0.4)

- Finding 2000 modules: -33% in folders, -47% by tag. Discovery stops at the search depth, priorities are read once.

### Not changed

- A module whose `Init` fails is still started (4.0 changed that).
- Modules with the same priority run in the order that the unstable `table.sort` leaves them in.
- `RelocateToReplicatedStorage` looks at all descendants, not only down to the search depth.
- Waiting for Actors has no time limit, and modules that replicate after the limits are not loaded later.
