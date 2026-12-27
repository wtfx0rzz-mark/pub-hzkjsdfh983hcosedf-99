# Movement arbitration integration tests

Run from the repository root with Python 3 and Luau:

    LUAU=/path/to/luau python3 tests/movement_arbitration/run_tests.py

The tests execute the actual teleport, rollback, mobile fly, and revive helpers
with a deterministic scheduler. They check that evasive ownership cancels stale
movement, restores collision, releases fly forces, and suppresses obsolete revive
return teleports. No game or network connection is used. Generated test files are
temporary and removed automatically.
