# FaceScan — isolated experimental package

Base: 3DMED-Next/CONTRATTO.md, Core schema 1. Depends only on Core.
No changes to the root package, the application or any other module.

## Implemented and tested on Linux

- Local triangulated OBJ with UV corner indices and MTL diffuse-map bytes; explicit source-unit conversion to mm; reject missing assets and paths outside the selected directory. No arbitrary polygons or advanced MTL options.
- Rigid three-anchor registration IOS → volume LPS and face → IOS → LPS. Additional correspondences are residual checks.
- FaceICP: point-to-point rigid least-squares refinement (Horn quaternion, Jacobi eigensolver, k-d tree, bounded deterministic sampling, correspondence distance limit, trimmed outliers, overlap and convergence checks). Use only corresponding selected surface regions, such as visible teeth or markers; not skin against enamel. ICP is local and can converge to an incorrect match.
- FaceRegistration.proposeRefined: both registration links are refined; the facial link uses the refined IOS pose. Confirmation requires both ICP convergences and caller-supplied ICP/landmark residual tolerances, then one CaseStore edit. Reject changed input snapshots before applying. No clinical tolerance is prescribed.
- FaceAssetStore: atomic local .faceasset file, version 1, containing geometry, UV corner indices, materials and image bytes; Core Scan.localAsset stores its relative filename. Reload verifies UUID, geometry and reference. No overwrite; undo/redo retains files. macOS additionally checks images with ImageIO (not exercised on Linux).
- FaceScenePreparation: material batches with LPS triangle corners and UVs, diffuse bytes, IOS and proposed tooth meshes with their poses, and four independent opacity values. The package supplies data, not a Metal renderer.

## Test result

Swift 6.2.1 / Linux x86_64, swift test --jobs 2 in the isolated FaceScan package:
9 XCTest tests passed, zero failures. Sources, manifest and tests were reconstructed locally from the GitHub connector, and every Git blob SHA matched the remote branch at 73847e5d55d03714f7dde1f4f4ae049f8f790422. All five Core source/manifest blob hashes also matched the base commit 10c96ba564ddc231654a73afa4a0414a53e663a4.

Tests cover exact rigid transformations, ICP recovery, rejected degeneracy and insufficient overlap, refined chained registration, residual gates, atomic undo, OBJ negative indices and UV seams, path rejection, independent opacity, CaseJSON + asset round trip, and proposed tooth layer transform. No patient data. ImageIO, native app, Metal rendering and visual acceptance have not been tested.

## Integration required (coordinator)

The root manifest currently lists only the seven original functional packages. Adding FaceScan as an eighth package requires a contract addendum and root app dependency approved by the coordinator. Do not duplicate the CaseStore.

1. App Workspace: choose a local case asset directory and grant sandbox access to the OBJ and its sibling assets. Call TexturedOBJ.load, FaceAssetStore.insert and FaceAssetStore.load on the existing store. Reopen the case asset directory with the JSON, and preserve its files for undo/redo. The current app saves only JSON and does not restore CBCT voxels.
2. Exam registration: supply correspondence selection and the common surface points (IOS/face local; CBCT LPS). Call FaceRegistration.proposeRefined off the UI thread, show its residuals/overlap, and confirm through the current store after checking input freshness. Registration should own any shared ICP implementation; this implementation is isolated pending coordination.
3. Shared Scene3D: current MetalViewport consumes SceneItem geometry. Extend its scene input with renderer-owned textured mesh/material and opacity support. The app maps FaceScenePayload to these types; do not make Scene3D depend directly on FaceScan. Convert Double to Float only in Scene3D, decode/upload diffuse images, retain UV seams and correct OBJ V orientation, render transparent surfaces and volume using shared depth and correct front-to-back ordering. Avoid duplicating the facial/IOS/proposed meshes already represented by SceneItem.items(in:). Test opaque face occlusion, translucent face with teeth visible, opacity zero, and correct depth in front/behind bone.
4. App/Prosthetics: provide explicit proposed tooth geometry distinct from original teeth and keep its approved pose in LPS. Map it to FaceScenePreparation; do not generate or infer proposed teeth from existing anatomy. No soft-tissue deformation is provided here.
5. Core/app must track accepted registration provenance and invalidate the accepted face alignment when source assets, IOS or volume change. Proposal freshness is checked at commit time, not after future edits. The module does not add a persisted dependency graph to Core.

Do not mark the feature fully operational until those integrations and macOS tests are complete. Prototype, not for clinical use.

Run: swift test --package-path 3DMED-Next/Packages/FaceScan
