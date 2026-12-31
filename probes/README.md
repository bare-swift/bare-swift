# Hostile-input probe

[RFC-0059](../rfcs/0059-hostile-input-probe.md). `Sources/HostileProbe` feeds hostile input to every indexed parser; `scripts/hostile-probe.py` pins each package to its indexed version, builds the probe in release and runs each target in its own process.

```sh
python3 scripts/hostile-probe.py /tmp/hostile-probe          # every target
python3 scripts/hostile-probe.py /tmp/hostile-probe json toml # some
```

To add a target, add an entry to `Targets.swift` with a valid seed input and, for a recursive format, the token that opens one level. The script adds the package from the index when the file imports its module.
