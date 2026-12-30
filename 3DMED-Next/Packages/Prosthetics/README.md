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
