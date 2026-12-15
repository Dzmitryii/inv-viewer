# Compatibility and testing

## 1.14.1 (build 22) · 2026-12-15

Local validation used macOS 27.3 on Apple Silicon, Swift 6.4.2, synthetic studies and the bundled demo. The build validated 324 English and Russian strings and the ad-hoc signature. A separate native run exercised the Metal renderer.

- Folder discovery rejected missing or invalid DICOM signatures at the beginning, middle and end of a synthetic stack. Valid extensionless studies and unrelated documents remained supported.
- Backup imports preserved the local link in both file/folder directions. Divergent explicit series IDs, hashes, titles and dates stopped the import. Eight concurrent imports retained all records.
- With a hard limit of 256 file descriptors, the suite restored and read back 4096 study documents. A separate 300-document journal resumed after a partial write. A conflict in the final entry prevented all remaining writes.
- The isolated demo profile exercised live MCP, direct jaw changes in both directions, invalidated image IDs, measurement bookmarks, 3D capture, disconnection and reopening a saved MPR ruler after restart. A synthetic AppKit run checked PNG export after changing jaws.

The tests do not establish clinical accuracy or coverage of all scanner exports. Local checks did not cover Intel hardware, macOS 14, notarization or installation on another Mac. See [GitHub Actions](https://github.com/Dzmitryii/inv-viewer/actions/workflows/verify.yml) for separate CI results.

## Previous release · 1.14.0 (build 21), 2026-11-12

The [published release commit](https://github.com/Dzmitryii/inv-viewer/actions/runs/43288607792) also passed CI on macOS 15 Apple Silicon and Intel runners, including the Metal fixture (18 PASS, 0 SKIP per runner). This checks the build and test suite; downloaded-app installation on another Mac remains a separate check.

`bash build.sh --verify` passed from a clean source tree on macOS 27.2.1 / arm64: **17 PASS lines, one headless Metal SKIP**, 323 English/Russian interface strings, valid ad-hoc code signature. The run used the bundled demo and synthetic fixtures.

The headless process had no Metal device. Metal rendering was tested separately in the running app through MCP. [The capture transcript](assets/mcp-transcript.json) records view/slice changes, rotation and clipping. Other GPU configurations still need testing.

| Capability | Evidence / scope |
|---|---|
| INVFile 2.0, little-endian unsigned 16-bit volume with raw JPEG 2000 blocks | Bundled 400×400×300 clinical demo, decoder validation, synthetic multi-block lossless round trip |
| Explicit/Implicit VR Little Endian DICOM, 8/16-bit monochrome, regular axis-aligned geometry | Synthetic fixtures: nested series, selection, geometry, incomplete/truncated rejection |
| Single-file CT opened as file or folder | Identity and lossless legacy-note migration fixtures |
| Large DICOM header and MONOCHROME1 | Discovery and normalized-arch regression fixtures |
| Panorama, both arches, sections, linked MPR | Geometry/interpolation/physical-spacing fixtures and actual demo capture |
| Persistence and metadata backup | Isolation, duplicate/stale-write rejection, schema/checksum/conflict checks, interrupted journal recovery |
| Cancellation | Cancelled load/arch work does not publish results |
| Local MCP capture | Actual stdio requests, returned images and state transitions on Apple Silicon |
| Apple Silicon source build | Verified locally |
| Intel CI / public GitHub CI | Both macOS 15 jobs passed for 1.14.0 |
| Developer ID, notarization, another Mac download, execution on minimum macOS 14 | Not completed; release gates remain |
| Clinical accuracy / scanner calibration | Not validated |

### Additional checks for 1.14.0

Earlier checks of the same version covered MCP reconnect/disconnect behavior, saved-ruler reopening, patient creation, DICOM attachment, rejection of a different replacement file, exact-copy relinking and persistence after restart. They also included per-voxel comparisons for one INV study and one classic DICOM study against private reference volumes. Those private inputs are not distributed. These checks were not repeated during the documentation revision.

## Format limits

Compressed DICOM transfer syntaxes, oblique/irregular acquisitions, non-Part-10 files, and proprietary implant plans, nerve traces, models or simulations are not supported. Other INV layouts may be rejected. An anatomical orientation label requires recognized metadata; otherwise the viewer uses volume axes.

Before a release, repeat the native checks and both architecture CI jobs described in [RELEASING.md](../RELEASING.md). Report compatible exports using the issue template without sharing patient data.
