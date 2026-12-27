# Chest Run recovery tests

Requires Python 3 and the Luau command-line interpreter.

From the repository root:

    LUAU=/path/to/luau python3 tests/chest_run/run_tests.py

When luau is on PATH, omit LUAU.

The runner extracts the actual lifecycle, opening, collection, capture, hover,
skip, and run-loop functions from chestRun.lua and executes them with a
deterministic cooperative scheduler and mocked Roblox services. Generated test
code lives in a temporary directory and is removed automatically.

Scenarios cover death with a retained root part, death before opening and during
collection, respawn, same-character revival, removed-character events, partial
capture evidence, streamed-out chests, rapid stop/start, stopping tracking,
skipping, destruction, drag ownership, and inventory item revalidation.

These tests do not replace an in-game test of the game's server responses,
streaming behavior, and character revival sequence.
