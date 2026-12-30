# Prosthetics — MUA planning preview

The mathematical preview is stored in the Prosthetics package. CONTRATTO.md has now been read. The original impianti_mua.json was not present in the branch at integration time. No production catalog or manufacturer dimensions are invented; test fixtures are synthetic.

- Patient LPS millimetres, Double, directed coronal prosthetic axis. The axis origin is the platform reference, not a measured MUA shoulder.
- Exact manufacturer/interface matching; CS and CHC are not interchangeable. Alpha-Bio validation: 4.8 mm at 0/17/30 degrees, 3.5 mm straight only, actual rows must come from the original catalog.
- Six indexed positions by default, configurable count and phase, assumed from hexagon and not manufacturer-verified. Implant roll is already incorporated in radialZero.
- Minimize worst directed pairwise divergence, then sum. Keep equal-axis heights/diameters as alternative SKUs. A finite node budget returns best-so-far with exhaustive=false.
- No torque output; in particular angled CHC torque must remain hidden because sources disagree.
- No changes to Core schema, CaseStore, UI or clinical availability flag. Core Implant currently has no connection/catalog identity and MUA has no persisted selection/index. A future adapter must bind those to the same CaseStore transaction, preserve stable UUIDs and invalidate MUA and downstream Bar according to CONTRATTO.md. Do not mark derived objects current without reconstruction. No second mutable session.
- Pending: original catalog adapter, Core pose/selection integration, verified MUA mesh and UI, macOS integration tests. Not clinically validated.

Tests: from 3DMED-Next on macOS, run swift test --filter MUAPlanningTests. The prior standalone preview passed five synthetic XCTest tests on Linux; the full integrated package has not been built on macOS.


## Bar planning kernel

- `BarPlanning.Design` holds ordered MUA UUIDs, editable LPS waypoints per span, round/oval/rectangular profile and independent distal extensions. No default commercial dimensions.
- `Platform` must be supplied by the MUA adapter with the real local prosthetic shoulder centre and coronal direction, bound to the exact current Core MUA snapshot with nonempty mesh. Never use implant origin or MUAPlanning.Axis.origin as a substitute. Core has no shoulder field yet; the adapter is still required.
- The closed swept envelope has its inferior midline at each platform centre (point contact, not manufacturer-specific mating geometry, screw channels or a fabrication-ready bar). Polyline sweep, triangulated caps, oriented edge incidence and bounded nonadjacent face intersection checks; sharp bends and degenerate frames can be rejected. Adjacent-face overlaps are not exhaustively certified.
- `rebuild(in:id:design:platforms:)` uses the caller's single CaseStore transaction and preserves bar ID on rebuild. Core handles invalidation/undo/export. The mesh is LPS with identity transform, available to Scene3D through Core.Bar. No renderer or app UI changes here. Current means dependency freshness only.
- Bone intersection uses segmented bone meshes in LPS, triangle intersection and closed-shell winding containment. Missing/invalid/open/budget-exhausted data yields indeterminate unless a collision was detected. No direct voxel collision, no anatomical completeness guarantee. Recheck boneStatus after segmentation edits. No strength or cantilever safety assessments.
- Core schema 1 stores only resulting mesh, MUA IDs and state; editable design and platform frames must be retained by the application during editing. Persistent parametric design, verified MUA adapter and UI/Scene3D integration require coordination outside this module; not implemented here.

Synthetic tests: `cd 3DMED-Next/Packages/Prosthetics && swift test`. Not for clinical use.
