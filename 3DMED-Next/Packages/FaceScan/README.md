# FaceScan — isolated experimental package

Base: 3DMED-Next/CONTRATTO.md, Core schema 1. Depends only on Core.
No changes to the root package, the application or any other module.

Implemented:
- Local triangulated OBJ with UV corner indices and MTL diffuse-map bytes; explicit source-unit conversion to mm; reject missing assets and paths outside the selected directory. No image decoding, GPU allocation, arbitrary polygons or advanced MTL options.
- Rigid three-anchor registration IOS → volume LPS and face → IOS → LPS. Additional correspondences are residual checks, not an ICP refinement. Explicit residual limit and confirmation through one CaseStore edit; reject changed input snapshots before applying. No clinical tolerance is prescribed.
- Four independent opacity values for face, CBCT, IOS and proposed teeth. These are presentation state only.
- Synthetic unit tests: known rigid transformations, degenerate points, residual, atomic registration and undo, OBJ UV/texture bytes and path rejection, independent opacity.

## Integration required (coordinator)

The root manifest currently lists only the seven original functional packages. Adding FaceScan as an eighth package requires a contract addendum and root app dependency approved by the coordinator. Do not duplicate the CaseStore.

Scene3D must consume textured geometry and UVs, decode textures, implement depth-aware transparency and render the supplied proposed tooth meshes in LPS; the application must supply a local file picker, correspondence selection and explicit confirmation. No proposed teeth generator or soft-tissue deformation is provided here. Registration should own any shared ICP implementation; this first-stage fit is isolated pending coordination.

Core currently persists Scan geometry/pose and one localAsset filename, not texture bundles or registration provenance. The application must keep original OBJ/MTL/images together in the case asset directory, reload them, and invalidate accepted face alignment when source assets, IOS or volume change. The proposal checks input freshness at commit time, not after future edits. Do not mark the feature fully operational until those integrations and tests are complete.

Run: swift test --package-path 3DMED-Next/Packages/FaceScan
Prototype, not for clinical use. No patient data in tests.
