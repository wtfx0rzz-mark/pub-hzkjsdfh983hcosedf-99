from pathlib import Path
import os
import subprocess
import sys
import tempfile

ROOT=Path(__file__).resolve().parent
source=Path(sys.argv[1]) if len(sys.argv)>1 else ROOT.parents[1]/'evasive.lua'
program=(ROOT/'mocks.luau').read_text()+(ROOT/'fixture.luau').read_text().replace('__SOURCE__',source.read_text())+(ROOT/'scenarios.luau').read_text()
with tempfile.TemporaryDirectory(prefix='.evasive-tests-',dir=ROOT) as tmp:
    script=Path(tmp)/'evasive_tests.luau'
    script.write_text(program)
    subprocess.run([os.environ.get('LUAU','luau'),str(script)],check=True)
