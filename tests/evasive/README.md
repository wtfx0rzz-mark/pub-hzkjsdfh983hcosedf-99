# Randomized Teleport regression tests

Requirements: Python 3 and the Luau CLI (`luau` on PATH, or set `LUAU` to its executable).

From the repository root:

```sh
python3 tests/evasive/run_evasive.py
```

The runner also accepts a path to another `evasive.lua` as its first argument. It executes the complete, current module factory against mocked Roblox services, instances, vectors, CFrames, camera objects, signals, and deterministic time/random inputs. Generated Luau files live in a temporary test directory and are removed after execution. The harness does not execute any game actions.

The 25 scenarios cover:

- Activation and release distances, clear-time hysteresis, enemy classification, and invalid characters.
- Bounded disk proposals, minimum hop separation, fixed activation centers, and no gradual drift.
- Missing, obstructed, steep, wet, elevated, or unsupported terrain, query failures, and destruction-plane clearance.
- A fixed camera subject while hopping, smooth release, external takeover, camera replacement, destroyed proxies, death, respawn, and revival.
- Repeated toggles, module reload and destruction cleanup, external character movement, and movement-ownership epochs.

Sampling assertions check the actual proposed coordinates against the area-uniform disk mapping. Accepted hops are conditioned on minimum separation and safe terrain, so the tests do not claim the final hop distribution is unconditionally uniform.

The mocks validate the module's control flow and state restoration. They do not simulate Roblox's default CameraModule orbit/zoom, client/server movement acceptance, streaming, collision geometry fidelity, or enemy metadata in a live game. Those behaviors still need an in-game check on desktop and mobile.
