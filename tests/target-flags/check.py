import json
from pathlib import Path
import shlex
import sys

for database in sys.argv[1:]:
    entries = json.loads(Path(database).read_text())
    for entry in entries:
        name = Path(entry["file"]).name
        flags = shlex.split(entry["command"])
        library = name in {"library.cpp", "library-test.cpp", "objcxx.mm", "interface.cppm"}
        assert ("-DTARGET_LIBRARY" in flags) == library, entry
        assert ("-DTARGET_APP" in flags) == (name == "main.cpp"), entry
        assert ("-DFLAG_VALUE=1" in flags) == (name != "objc.m"), entry
        assert ("-DFLAG_VALUE=2" in flags) == library, entry
        assert ("-Wno-deprecated-declarations" in flags) == library, entry
        if library:
            assert flags.index("-DFLAG_VALUE=1") < flags.index("-UFLAG_VALUE") < flags.index("-DFLAG_VALUE=2"), entry
            assert flags.index("-Werror") < flags.index("-Wno-deprecated-declarations"), entry
    assert entries, database
